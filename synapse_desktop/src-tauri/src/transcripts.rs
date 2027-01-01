//! Following the conversation of a harness that runs in a terminal: its session file grows as the
//! session goes, and what is appended is passed on. A run is made known by a registration, one small JSON
//! file in a folder of the terminal's own, which a wrapper command or this host writes when it starts the
//! harness.

use crate::environment::Environment;
use crate::harness::harness_run;
use crate::harness::parts::{Changed, Conversation, Pending};
use crate::messages::Harness;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// The harness whose conversation is passed on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SourceHarness {
    Claude,
    Codex,
    Opencode,
}

/// A conversation that is being followed.
#[derive(Clone, Debug, PartialEq)]
pub struct Source {
    pub id: String,
    pub harness: SourceHarness,
    pub cwd: String,
    /// The effort a Claude session was started with, when it is known.
    pub effort: Option<String>,
    /// The model a Claude session was started with, when it is known.
    pub model: Option<String>,
}

/// What the watcher tells.
#[derive(Clone)]
pub struct TranscriptEvents {
    pub on_source: Arc<dyn Fn(Source) + Send + Sync>,
    /// Complete lines of a session file, in order, as they were appended.
    pub on_lines: Arc<dyn Fn(String, Vec<String>) + Send + Sync>,
}

/// The harness a registration names.
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum RegisteredHarness {
    Claude,
    Codex,
    Opencode,
}

impl RegisteredHarness {
    /// The name, which is also the name of the harness's program.
    pub(crate) fn name(self) -> String {
        serde_json::to_value(self)
            .ok()
            .and_then(|name| name.as_str().map(String::from))
            .unwrap_or_default()
    }

    pub(crate) fn harness(self) -> Harness {
        match self {
            RegisteredHarness::Claude => Harness::Claude,
            RegisteredHarness::Codex => Harness::Codex,
            RegisteredHarness::Opencode => Harness::Opencode,
        }
    }
}

/// A run that is to be followed: where it started and when, and what names its file.
#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Registration {
    pub harness: RegisteredHarness,
    /// Claude: the id the run was started or resumed with, which names its file; none for a session
    /// resumed without its id. Codex: the id of a resumed session. OpenCode: the id of the session
    /// it was started with, which `opencode session export` takes.
    pub session_id: Option<String>,
    pub cwd: String,
    /// Where the harness keeps its files: the folder of Claude.
    pub config_dir: Option<String>,
    /// The home of Codex.
    pub home: Option<String>,
    /// Claude: the effort the run was started with, from its `--effort` or `CLAUDE_CODE_EFFORT_LEVEL`.
    pub effort: Option<String>,
    /// Claude: the model the run was started with, from its `--model` or `ANTHROPIC_MODEL`.
    pub model: Option<String>,
    /// Epoch milliseconds.
    pub started_at: i64,
}

/// What a terminal session holds of the watcher: adding a run the host knows and not a file, and ending.
pub trait TranscriptWatcher: Send + Sync {
    /// Follows the conversation the registration names, under `id`.
    fn register(&self, id: &str, registration: Registration);
    /// Stops following every conversation.
    fn stop(&self);
}

/// How an OpenCode session is read: it is a program to run, not a file.
pub type ExportSession = Arc<dyn Fn(Registration, String) -> Pending<Option<String>> + Send + Sync>;

/// What following the conversations of one terminal takes.
#[derive(Clone)]
pub struct WatchOptions {
    /// The folder the registrations are written in.
    pub dir: PathBuf,
    /// The home folder of the user, where harnesses keep what a registration does not name.
    pub home: PathBuf,
    pub events: TranscriptEvents,
    pub interval: Duration,
    pub export_session: Option<ExportSession>,
    /// How often an OpenCode session is exported.
    pub export_every: Duration,
}

impl WatchOptions {
    /// Watches `dir` for registrations, looking every 300 ms.
    pub fn new(dir: PathBuf, home: PathBuf, events: TranscriptEvents) -> WatchOptions {
        WatchOptions {
            dir,
            home,
            events,
            interval: Duration::from_millis(300),
            export_session: None,
            export_every: Duration::from_secs(1),
        }
    }
}

/// How a terminal session makes its watcher; the real one follows files, a test gives its own.
pub type WatchFactory = Arc<dyn Fn(WatchOptions) -> Arc<dyn TranscriptWatcher> + Send + Sync>;

/// The factory of the watchers that read the files.
pub fn file_watchers(environment: Environment) -> WatchFactory {
    Arc::new(move |mut options| {
        // A program is run to read an exported session, with the PATH of the app's environment:
        // the process of an app opened from the Dock has only the system's short one.
        if options.export_session.is_none() {
            options.export_session = Some(export_with(environment.clone()));
        }
        watch_transcripts(options) as Arc<dyn TranscriptWatcher>
    })
}

/// Reads an exported session the way its harness does; none for a harness that keeps a file.
fn export_with(environment: Environment) -> ExportSession {
    Arc::new(move |registration: Registration, id| {
        match harness_run(registration.harness.harness())
            .tracking
            .conversation
        {
            Conversation::Export { read, .. } => read(environment.clone(), registration, id),
            Conversation::File(_) => Box::pin(async { None }),
        }
    })
}

struct Follow {
    id: String,
    registration: Registration,
    file: Option<PathBuf>,
    offset: u64,
    /// The part of a last line that is not finished.
    partial: String,
    /// An exported session has no file to follow. Each message as it was last sent, by its id.
    sent: BTreeMap<String, String>,
    exported_at: Option<Instant>,
}

const MAX_LINES: usize = 200;
const MAX_CHARS: usize = 512 * 1024;
/// A session file written a little before the registration still belongs to it.
pub(crate) const SLACK_MS: i64 = 2000;

/// New complete lines of the file after the offset, and where the next read starts.
fn read_more(file: &Path, follow: &mut Follow) -> std::io::Result<(Vec<String>, u64)> {
    let size = fs::metadata(file)?.len();
    if size < follow.offset {
        // The file is shorter than it was: it was replaced, and is read from its start.
        follow.offset = 0;
        follow.partial.clear();
    }
    if size == follow.offset {
        return Ok((vec![], size));
    }
    let mut handle = fs::File::open(file)?;
    handle.seek(SeekFrom::Start(follow.offset))?;
    let mut buffer = Vec::new();
    handle.take(size - follow.offset).read_to_end(&mut buffer)?;
    let text = format!("{}{}", follow.partial, String::from_utf8_lossy(&buffer));
    let mut parts: Vec<&str> = text.split('\n').collect();
    follow.partial = parts.pop().unwrap_or("").to_string();
    Ok((
        parts
            .into_iter()
            .filter(|l| !l.trim().is_empty())
            .map(String::from)
            .collect(),
        size,
    ))
}

fn batches(lines: &[String]) -> Vec<Vec<String>> {
    let mut result: Vec<Vec<String>> = Vec::new();
    let mut current: Vec<String> = Vec::new();
    let mut chars = 0;
    for line in lines {
        if !current.is_empty() && (current.len() >= MAX_LINES || chars + line.len() > MAX_CHARS) {
            result.push(std::mem::take(&mut current));
            chars = 0;
        }
        chars += line.len();
        current.push(line.clone());
    }
    if !current.is_empty() {
        result.push(current);
    }
    result
}

struct State {
    follows: Vec<Follow>,
    seen: BTreeSet<String>,
}

/// Follows the files of the runs that are registered.
pub struct FileWatcher {
    options: WatchOptions,
    state: Mutex<State>,
    running: tokio::sync::Mutex<()>,
    stopped: AtomicBool,
}

fn source_harness(harness: RegisteredHarness) -> SourceHarness {
    match harness {
        RegisteredHarness::Claude => SourceHarness::Claude,
        RegisteredHarness::Codex => SourceHarness::Codex,
        RegisteredHarness::Opencode => SourceHarness::Opencode,
    }
}

impl FileWatcher {
    fn add(&self, id: &str, registration: Registration) {
        let (effort, model) = harness_run(registration.harness.harness())
            .tracking
            .started_with
            .map_or((None, None), |started| {
                started(&registration, &self.options.home)
            });
        let source = Source {
            id: id.to_string(),
            harness: source_harness(registration.harness),
            cwd: registration.cwd.clone(),
            effort,
            model,
        };
        self.state.lock().unwrap().follows.push(Follow {
            id: id.to_string(),
            registration,
            file: None,
            offset: 0,
            partial: String::new(),
            sent: BTreeMap::new(),
            exported_at: None,
        });
        (self.options.events.on_source)(source);
    }

    fn read_registrations(&self) {
        let mut names: Vec<String> = fs::read_dir(&self.options.dir)
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().to_string())
            .collect();
        names.sort();
        for name in names {
            if !name.ends_with(".json") || name.starts_with('.') {
                continue;
            }
            if !self.state.lock().unwrap().seen.insert(name.clone()) {
                continue;
            }
            // A file that is not a registration says nothing.
            let Ok(text) = fs::read_to_string(self.options.dir.join(&name)) else {
                continue;
            };
            let Ok(registration) = serde_json::from_str::<Registration>(&text) else {
                continue;
            };
            let id = registration
                .session_id
                .clone()
                .unwrap_or_else(|| name.trim_end_matches(".json").to_string());
            self.add(&id, registration);
        }
    }

    /// The messages of an exported session that are new or have changed since the last look, which
    /// is taken no more often than the export can be run.
    async fn poll_export(&self, index: usize, changed: Changed) {
        let (registration, session_id, id) = {
            let mut state = self.state.lock().unwrap();
            let follow = &mut state.follows[index];
            if follow
                .exported_at
                .is_some_and(|at| at.elapsed() < self.options.export_every)
            {
                return;
            }
            follow.exported_at = Some(Instant::now());
            let Some(session_id) = follow.registration.session_id.clone() else {
                return;
            };
            (follow.registration.clone(), session_id, follow.id.clone())
        };
        let export = self
            .options
            .export_session
            .clone()
            .unwrap_or_else(|| export_with(Environment::from_process()));
        let Some(exported) = export(registration, session_id).await else {
            return;
        };
        if self.stopped.load(Ordering::SeqCst) {
            return;
        }
        let lines = {
            let mut state = self.state.lock().unwrap();
            changed(&exported, &mut state.follows[index].sent)
        };
        for batch in batches(&lines) {
            (self.options.events.on_lines)(id.clone(), batch);
        }
    }

    /// Looks at the folder and at the files once.
    pub async fn poll(&self) {
        let Ok(_running) = self.running.try_lock() else {
            return;
        };
        if self.stopped.load(Ordering::SeqCst) {
            return;
        }
        self.read_registrations();
        let count = self.state.lock().unwrap().follows.len();
        for index in 0..count {
            if self.stopped.load(Ordering::SeqCst) {
                return;
            }
            let harness = self.state.lock().unwrap().follows[index]
                .registration
                .harness;
            let find = match harness_run(harness.harness()).tracking.conversation {
                Conversation::Export { changed, .. } => {
                    self.poll_export(index, changed).await;
                    continue;
                }
                Conversation::File(find) => find,
            };
            let (id, lines) = {
                let mut state = self.state.lock().unwrap();
                let taken: BTreeSet<PathBuf> = state
                    .follows
                    .iter()
                    .filter_map(|f| f.file.clone())
                    .collect();
                let follow = &mut state.follows[index];
                if follow.file.is_none() {
                    follow.file = find(&follow.registration, &self.options.home, &taken);
                }
                let Some(file) = follow.file.clone() else {
                    continue;
                };
                let Ok((lines, size)) = read_more(&file, follow) else {
                    continue;
                };
                // The offset is where this read ended, the part of a line that is not finished apart.
                follow.offset = size;
                (follow.id.clone(), lines)
            };
            for batch in batches(&lines) {
                (self.options.events.on_lines)(id.clone(), batch);
            }
        }
    }
}

impl TranscriptWatcher for FileWatcher {
    fn register(&self, id: &str, registration: Registration) {
        self.add(id, registration);
    }

    fn stop(&self) {
        self.stopped.store(true, Ordering::SeqCst);
    }
}

/// A watcher that looks at its files every `interval`, until it is stopped.
pub fn watch_transcripts(options: WatchOptions) -> Arc<FileWatcher> {
    let interval = options.interval;
    let watcher = Arc::new(FileWatcher {
        options,
        state: Mutex::new(State {
            follows: vec![],
            seen: BTreeSet::new(),
        }),
        running: tokio::sync::Mutex::new(()),
        stopped: AtomicBool::new(false),
    });
    let again = Arc::downgrade(&watcher);
    tokio::spawn(async move {
        loop {
            tokio::time::sleep(interval).await;
            let Some(watcher) = again.upgrade() else {
                return;
            };
            if watcher.stopped.load(Ordering::SeqCst) {
                return;
            }
            watcher.poll().await;
        }
    });
    watcher
}
