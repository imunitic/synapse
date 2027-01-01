//! What a harness gives the app beside what `synapse harness` says of it: its history, its usage
//! and its models, any of which it may lack, and how the app starts and follows it, which every
//! harness has.

use crate::agents::{Access, AgentRun, Command};
use crate::environment::Environment;
use crate::inject::SessionPlan;
use crate::messages::{Harness, ModelCatalog, PastSession, Workspace};
use crate::models::ProgramRunner;
use crate::transcripts::{RegisteredHarness, Registration};
use crate::usage::{RunOutput, UsageReading};
use crate::wrap::Variables;
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::ffi::OsStr;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, SystemTime};

/// A boxed future, as a method of a trait or a function pointer gives one.
pub type Pending<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// What a harness remembers of the folders and sessions it was used in. A file that is missing or
/// cannot be read gives none.
#[derive(Clone, Copy)]
pub struct HarnessHistory {
    /// The folders it already works in, the most recently used first.
    pub workspaces: fn(&Environment) -> Vec<Workspace>,
    /// The newest sessions it kept, the most recently used first.
    pub sessions: fn(&Environment) -> Vec<PastSession>,
}

/// What a read of usage may run and look at on this machine.
pub trait UsageHost: Send + Sync {
    /// The program of that name on the host's PATH.
    fn find_program(&self, name: &str) -> Option<PathBuf>;
    /// Runs a program to its end in `cwd`, with nothing on stdin; an error when it cannot be
    /// started or takes longer than `timeout`.
    fn run(
        &self,
        program: PathBuf,
        args: Vec<String>,
        cwd: PathBuf,
        timeout: Duration,
    ) -> Pending<Result<RunOutput, String>>;
    fn work_dir(&self) -> Pending<PathBuf>;
    /// The PATH programs are found on, for a program that is started and talked to.
    fn path(&self) -> String;
    fn now(&self) -> SystemTime;
}

pub type ReadUsage = fn(Arc<dyn UsageHost>) -> Pending<UsageReading>;

/// Reads the models a harness can be asked to use by running it with these variables; a list that
/// cannot be had is empty.
pub type ReadModels = fn(ProgramRunner, BTreeMap<String, String>) -> Pending<ModelCatalog>;

#[derive(Clone, Copy)]
pub struct HarnessParts {
    pub harness: Harness,
    /// The name a person knows it by.
    pub label: &'static str,
    pub history: Option<HarnessHistory>,
    pub usage: Option<ReadUsage>,
    pub models: Option<ReadModels>,
}

pub(crate) fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

/// What the command of a session that writes or reads the vault is made from.
pub struct NoteAsk<'a> {
    /// How the harness is started with Synapse loaded.
    pub plan: &'a SessionPlan,
    pub prompt: &'a str,
    /// The folders the session writes in besides its own.
    pub writable: &'a [String],
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
    /// The session prints its events as JSON lines.
    pub stream: bool,
    pub access: Access,
}

/// How the app starts a harness with no terminal.
#[derive(Clone, Copy)]
pub struct HarnessLaunch {
    /// A command runs only when the whole of it is allowed, so the prompt says which ones are.
    pub allows_only_listed_commands: bool,
    /// Gives the synapse program its input from a file, as a command that carries the text is
    /// refused.
    pub writes_from_files: bool,
    /// Why an effort is refused when no model is named; none when an effort stands alone.
    pub effort_needs_model: Option<&'static str>,
    /// The session that can read and answer but not change or run anything.
    pub answer_command: fn(&AgentRun) -> Command,
    pub note_command: fn(&NoteAsk) -> Command,
    /// The final text among the events of a session, empty when there is none.
    pub final_text: fn(&[Value]) -> String,
}

/// A session of a harness in a terminal.
pub struct TabSession {
    /// Added to the arguments the harness is started with.
    pub args: Vec<String>,
    /// What the conversation is known by.
    pub id: String,
    /// The session id its registration names.
    pub session_id: Option<String>,
    /// The variable of the harness's environment that names its home, for the registration.
    pub home_variable: Option<&'static str>,
}

/// The messages of an exported session that are new or changed, each as a line. The map holds what
/// was sent and is brought up to date.
pub type Changed = fn(&str, &mut BTreeMap<String, String>) -> Vec<String>;

/// Where the conversation of a run is read from.
#[derive(Clone, Copy)]
pub enum Conversation {
    /// A file that grows: gives the file of the run, none while there is none, from the user's
    /// home and the files other runs have.
    File(fn(&Registration, &Path, &BTreeSet<PathBuf>) -> Option<PathBuf>),
    /// An export of the whole session that is asked for again.
    Export {
        /// The session as text, or none when it cannot be had yet.
        read: fn(Environment, Registration, String) -> Pending<Option<String>>,
        changed: Changed,
    },
}

/// The effort and the model a run was started with, from its registration and the user's home.
pub type StartedWith = fn(&Registration, &Path) -> (Option<String>, Option<String>);

/// How the app follows a harness that runs in a terminal.
#[derive(Clone, Copy)]
pub struct HarnessTracking {
    /// The name a registration has for it.
    pub registered_as: RegisteredHarness,
    /// What it sets for the programs it starts, which tells one of them that it is inside a session
    /// and how to reach it.
    pub session_variables: &'static [&'static str],
    /// The session to start, or to resume by its id.
    pub tab_session: fn(Option<&str>) -> TabSession,
    /// Where the harness tells them.
    pub started_with: Option<StartedWith>,
    pub conversation: Conversation,
    /// Writes the registration of a run that was typed in a shell, into the folder, and gives the
    /// arguments that go before the typed ones.
    pub wrap: fn(&OsStr, &[String], &Variables) -> Vec<String>,
}

/// Every harness has both.
#[derive(Clone, Copy)]
pub struct HarnessRun {
    pub launch: HarnessLaunch,
    pub tracking: HarnessTracking,
}
