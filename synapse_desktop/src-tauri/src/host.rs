//! The host as a whole: every family of messages and the terminal sessions, made for one machine, and
//! the way a connection is served by them. Whatever carries the connection (a WebSocket for the served
//! build, Tauri's IPC for the desktop build) gives it a `HostLink`.

use crate::agent_runs::Listening;
use crate::dispatch::{serve, Connection, Handlers, ServeOptions};
use crate::environment::Environment;
use crate::families::{agent_families, first_families, last_families, next_families, Context};
use crate::harness::Synapse;
use crate::inject::{injected_dir, InjectDeps};
use crate::link::HostLink;
use crate::protocol::{Capabilities, HostKind};
use crate::status::with_content_root;
use crate::terminal::{Sessions, TerminalDeps};
use crate::terminal_bus::{terminal_handlers, terminal_stream, ChannelSink};
use crate::topics::{subscriber, with_terminals, TopicTiming};
use std::collections::BTreeMap;
use std::future::Future;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

/// The one user this host serves, to whom a session belongs.
const LOCAL_USER: &str = "local";

/// How long a terminal session has after SIGHUP before what is left of it gets SIGKILL.
const SESSION_GRACE: Duration = Duration::from_secs(2);

/// The host of one machine: what answers its messages and holds its terminal sessions.
pub struct Host {
    context: Arc<Context>,
    sessions: Sessions,
    capabilities: Capabilities,
}

impl Host {
    /// A host that runs programs on this machine.
    pub fn system(environment: Environment, kind: HostKind, bundled_roots: Vec<PathBuf>) -> Host {
        Host::system_with_terminals(
            environment,
            kind,
            bundled_roots,
            BTreeMap::new(),
            BTreeMap::new(),
        )
    }

    /// As `system`, with variables every terminal gets on top, such as where `synapse-open` sends a
    /// link when the host serves the page in a browser, and variables only shell and harness tabs
    /// get, such as where an agent's run is handed to (`serve_agent_runs`).
    pub fn system_with_terminals(
        environment: Environment,
        kind: HostKind,
        bundled_roots: Vec<PathBuf>,
        terminal_environment: BTreeMap<String, String>,
        tab_environment: BTreeMap<String, String>,
    ) -> Host {
        // The app's own programs get the content root; the terminals keep the environment they had.
        let programs = with_content_root(environment.clone(), &bundled_roots);
        let inject = InjectDeps {
            data_dir: injected_dir(&environment),
            synapse: Synapse::system(programs.env.clone(), environment.home.clone()),
            environment: environment.clone(),
        };
        let context = Arc::new(Context::system(programs, bundled_roots));
        let mut deps = TerminalDeps::system(environment, context.config_file.clone(), inject);
        // A harness that just ended has likely changed its usage.
        let usage = context.usage.clone();
        deps.on_exit = Some(Arc::new(move || usage.nudge()));
        deps.terminal_environment = terminal_environment;
        deps.tab_environment = tab_environment;
        let sessions = Sessions::new(deps);
        Host {
            context,
            sessions,
            capabilities: Capabilities {
                host: kind,
                shell: true,
                install_actions: true,
            },
        }
    }

    /// Runs the interactive runs agents ask for on `runs` in terminals of this host, until the host
    /// ends.
    pub fn serve_agent_runs(&self, runs: Listening) -> impl Future<Output = ()> + Send + 'static {
        runs.serve(self.sessions.clone(), LOCAL_USER.into())
    }

    /// What every family of messages works with.
    pub fn context(&self) -> &Arc<Context> {
        &self.context
    }

    /// The models of the harnesses are read again, behind whatever is kept of them.
    pub async fn refresh_models(&self) {
        self.context.models.refresh_all().await;
    }

    /// Stops the runs and the refreshes of code indexes this app started and the command that follows
    /// the brain, and ends every terminal session; returns by `limit`, whatever the sessions do.
    pub async fn shutdown(&self, limit: Duration) {
        let _ = tokio::time::timeout(limit, async {
            self.context.brain.stop();
            self.context.runs.stop_all();
            self.context.code_indexes.stop_all();
            self.sessions.shutdown(SESSION_GRACE).await;
        })
        .await;
    }

    /// Serves one connection until it closes. A connection that goes leaves its sessions running.
    pub fn connect(&self, link: HostLink) -> Connection {
        let sink = ChannelSink::sink(link.outgoing.clone());
        let mut handlers = Handlers::new();
        first_families(&mut handlers, self.context.clone());
        next_families(&mut handlers, self.context.clone());
        agent_families(&mut handlers, self.context.clone());
        last_families(&mut handlers, self.context.clone());
        terminal_handlers(
            &mut handlers,
            self.sessions.clone(),
            LOCAL_USER.into(),
            sink.clone(),
        );
        let mut options = ServeOptions::new(handlers, self.capabilities.clone());
        options.subscribe = Some(with_terminals(
            self.sessions.clone(),
            subscriber(self.context.clone(), TopicTiming::default()),
        ));
        options.on_stream = Some(terminal_stream(
            self.sessions.clone(),
            LOCAL_USER.into(),
            sink.clone(),
        ));
        options.report = Some(Arc::new(|error| eprintln!("{error}")));
        let (sessions, closing) = (self.sessions.clone(), sink);
        options.on_close = Some(Arc::new(move || sessions.detach_all(&closing)));
        serve(link, options)
    }
}
