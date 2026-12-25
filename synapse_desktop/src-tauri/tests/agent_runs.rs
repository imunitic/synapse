//! An agent's interactive run, asked for over HTTP and run in a terminal of the host. The same cases
//! as the Node host's `agent-runs.test.ts`.

use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use synapse_desktop_host::agent_runs;
use synapse_desktop_host::dispatch::{serve, Handlers, ServeOptions};
use synapse_desktop_host::environment::Environment;
use synapse_desktop_host::link::{link_pair, ClientLink};
use synapse_desktop_host::protocol::{Capabilities, ClientMessage, HostKind, HostMessage, Topic};
use synapse_desktop_host::pty::{EndSignal, OnEvent, Pty, PtyEvent, SpawnOptions, SpawnPty};
use synapse_desktop_host::status::LoginEnvironment;
use synapse_desktop_host::terminal::{
    PlanFn, Schedule, Sessions, Sink, TerminalDeps, DETACHED_TTL,
};
use synapse_desktop_host::terminal_bus::{terminal_handlers, terminal_stream, ChannelSink};
use synapse_desktop_host::topics::with_terminals;
use synapse_desktop_host::transcripts::{Registration, TranscriptWatcher, WatchFactory};
use tempfile::{tempdir, TempDir};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::mpsc::UnboundedReceiver;

// ---- The fakes ------------------------------------------------------------------------------------

struct FakePty {
    on_event: OnEvent,
}

impl FakePty {
    fn print(&self, text: &str) {
        (self.on_event)(PtyEvent::Data(text.to_string()));
    }
    fn end(&self, code: i32) {
        (self.on_event)(PtyEvent::Exit(code));
    }
}

struct Handle(Arc<FakePty>);

impl Pty for Handle {
    fn write(&self, _data: &str) {}
    fn resize(&self, _cols: u16, _rows: u16) {}
    fn kill(&self) {
        // As a program ended by SIGHUP: the pty gives 0.
        self.0.end(0);
    }
    fn signal(&self, _signal: EndSignal) {
        self.0.end(143);
    }
}

struct NoWatcher;

impl TranscriptWatcher for NoWatcher {
    fn register(&self, _id: &str, _registration: Registration) {}
    fn stop(&self) {}
}

#[derive(Clone)]
struct Spawned {
    file: String,
    args: Vec<String>,
    cwd: String,
    env: BTreeMap<String, String>,
    pty: Arc<FakePty>,
}

struct Expiry {
    after: Duration,
    action: Option<Box<dyn FnOnce() + Send>>,
    cancelled: Arc<AtomicBool>,
}

struct World {
    dir: TempDir,
    work: PathBuf,
    spawned: Arc<Mutex<Vec<Spawned>>>,
    sessions: Sessions,
    max_terminals: Arc<AtomicUsize>,
    fail_spawn: Arc<AtomicBool>,
    expiries: Arc<Mutex<Vec<Expiry>>>,
    /// The client of a connection subscribed to `terminals`, and what it was told.
    announcements: UnboundedReceiver<HostMessage>,
    _subscriber: tokio::sync::mpsc::UnboundedSender<ClientMessage>,
    address: String,
    token: String,
}

fn capabilities() -> Capabilities {
    Capabilities {
        host: HostKind::Fake,
        shell: true,
        install_actions: false,
    }
}

async fn world() -> World {
    let dir = tempdir().unwrap();
    let work = dir.path().join("work");
    std::fs::write(
        dir.path().join("config.json"),
        json!({
            "workDir": work, "definitionPaths": [], "defaultHarness": null,
            "env": { "FROM_APP": "yes" }, "recentVaults": []
        })
        .to_string(),
    )
    .unwrap();
    let spawned: Arc<Mutex<Vec<Spawned>>> = Default::default();
    let fail_spawn = Arc::new(AtomicBool::new(false));
    let (s, f) = (spawned.clone(), fail_spawn.clone());
    let spawn: SpawnPty = Arc::new(move |file, args, options: SpawnOptions, on_event| {
        if f.load(Ordering::SeqCst) {
            return Err("no such program".into());
        }
        let pty = Arc::new(FakePty { on_event });
        s.lock().unwrap().push(Spawned {
            file: file.into(),
            args: args.to_vec(),
            cwd: options.cwd,
            env: options.env,
            pty: pty.clone(),
        });
        Ok(Box::new(Handle(pty)))
    });
    let plan: PlanFn = Arc::new(|kind| {
        Box::pin(async move {
            let pipeline = format!("{kind:?}") == "Pipeline";
            Ok(synapse_desktop_host::inject::SessionPlan {
                command: if pipeline { "synapse-pipeline" } else { "sh" }.into(),
                args: vec![],
                env: BTreeMap::new(),
                loaded: false,
                note: String::new(),
            })
        })
    });
    let watch: WatchFactory = Arc::new(|_| Arc::new(NoWatcher));
    let expiries: Arc<Mutex<Vec<Expiry>>> = Default::default();
    let x = expiries.clone();
    let schedule: Schedule = Arc::new(move |action, after| {
        let cancelled = Arc::new(AtomicBool::new(false));
        x.lock().unwrap().push(Expiry {
            after,
            action: Some(action),
            cancelled: cancelled.clone(),
        });
        Box::new(move || cancelled.store(true, Ordering::SeqCst))
    });
    let max_terminals = Arc::new(AtomicUsize::new(8));
    let env = [
        ("PATH", "/usr/bin"),
        ("SYNAPSE_DESKTOP_AGENT", "1"),
        ("SYNAPSE_DESKTOP_RUNS", "http://outer"),
        ("SYNAPSE_DESKTOP_RUNS_TOKEN", "outer"),
    ]
    .iter()
    .map(|(k, v)| (k.to_string(), v.to_string()))
    .collect();
    let sessions = Sessions::new(TerminalDeps {
        environment: Environment {
            env,
            home: dir.path().to_path_buf(),
        },
        config_file: dir.path().join("config.json"),
        spawn,
        plan,
        max_terminals: max_terminals.clone(),
        sessions_root: dir.path().join("sessions"),
        watch,
        schedule,
        login_environment: LoginEnvironment::new(|| async {
            Some(BTreeMap::from([(
                "SYNAPSE_PIPELINE_WORK_DIR".to_string(),
                "/elsewhere".to_string(),
            )]))
        }),
        on_exit: None,
        terminal_environment: BTreeMap::new(),
        tab_environment: agent_runs::environment("127.0.0.1:7", "tab-token"),
    });

    let listening = agent_runs::listen().unwrap();
    let variables = listening.environment();
    let address = variables["SYNAPSE_DESKTOP_RUNS"]
        .strip_prefix("http://")
        .and_then(|rest| rest.strip_suffix("/agent-runs"))
        .unwrap()
        .to_string();
    let token = variables["SYNAPSE_DESKTOP_RUNS_TOKEN"].clone();
    tokio::spawn(listening.serve(sessions.clone(), "local".into()));

    let (client, host) = link_pair();
    let mut options = ServeOptions::new(Handlers::new(), capabilities());
    options.subscribe = Some(with_terminals(
        sessions.clone(),
        Arc::new(|_, _, _| Box::pin(async { Box::new(|| {}) as _ })),
    ));
    serve(host, options);
    let ClientLink {
        mut incoming,
        outgoing,
    } = client;
    outgoing
        .send(ClientMessage::Subscribe {
            topic: Topic::parse("terminals").unwrap(),
            after: None,
        })
        .unwrap();
    assert!(matches!(
        incoming.recv().await,
        Some(HostMessage::Hello { .. })
    ));
    tokio::time::sleep(Duration::from_millis(20)).await;

    World {
        dir,
        work,
        spawned,
        sessions,
        max_terminals,
        fail_spawn,
        expiries,
        announcements: incoming,
        _subscriber: outgoing,
        address,
        token,
    }
}

// ---- A caller -------------------------------------------------------------------------------------

struct Answer {
    stream: TcpStream,
    read: Vec<u8>,
}

impl Answer {
    /// The status, once the headers are there.
    async fn status(&mut self) -> u16 {
        let mut buffer = [0u8; 4096];
        while !self.read.windows(4).any(|w| w == b"\r\n\r\n") {
            let count = self.stream.read(&mut buffer).await.unwrap();
            assert!(count > 0, "the connection closed before its headers");
            self.read.extend_from_slice(&buffer[..count]);
        }
        String::from_utf8_lossy(&self.read)[9..12].parse().unwrap()
    }

    /// The body, when the host has sent all of it.
    async fn body(mut self) -> Value {
        self.stream.read_to_end(&mut self.read).await.unwrap();
        let text = String::from_utf8(self.read).unwrap();
        let (head, body) = text.split_once("\r\n\r\n").unwrap();
        if !head.contains("chunked") {
            return serde_json::from_str(body).unwrap();
        }
        let (size, rest) = body.split_once("\r\n").unwrap();
        let size = usize::from_str_radix(size, 16).unwrap();
        assert_eq!(&rest[size..], "\r\n0\r\n\r\n");
        serde_json::from_str(&rest[..size]).unwrap()
    }
}

async fn request(world: &World, method: &str, path: &str, token: &str, body: &str) -> Answer {
    let mut stream = TcpStream::connect(&world.address).await.unwrap();
    let head = format!(
        "{method} {path} HTTP/1.1\r\nhost: {}\r\nauthorization: Bearer {token}\r\ncontent-length: {}\r\n\r\n",
        world.address,
        body.len()
    );
    stream.write_all(head.as_bytes()).await.unwrap();
    stream.write_all(body.as_bytes()).await.unwrap();
    Answer {
        stream,
        read: vec![],
    }
}

async fn post(world: &World, body: Value) -> Answer {
    request(
        world,
        "POST",
        "/agent-runs",
        &world.token,
        &body.to_string(),
    )
    .await
}

const RUN: [&str; 3] = ["run", "Sample", "--interactive"];

fn run_with(more: &[&str]) -> Vec<String> {
    RUN.iter().chain(more).map(|a| a.to_string()).collect()
}

/// Posts a run and waits until its program is started. The headers are there by then.
async fn begin(world: &World, args: &[String], input: Option<&str>) -> (Answer, Spawned, String) {
    let count = world.spawned.lock().unwrap().len();
    let mut body = json!({ "args": args, "cwd": world.dir.path() });
    if let Some(input) = input {
        body["input"] = json!(input);
    }
    let mut answer = post(world, body).await;
    assert_eq!(answer.status().await, 200);
    let run = world.spawned.lock().unwrap()[count].clone();
    let option = if args.iter().any(|a| a == "--continue") {
        "--continue"
    } else {
        "--id"
    };
    let at = run.args.iter().position(|a| a == option).unwrap();
    let id = run.args[at + 1].clone();
    (answer, run, id)
}

fn record(world: &World, id: &str, status: &str, result: &str, failure: Value) {
    let folder = world.work.join("pipelines").join(id);
    std::fs::create_dir_all(&folder).unwrap();
    let text = format!(
        r#"{{"id":"{id}","pipeline":"Recorded","status":"{status}","state":{{"initial_input":{{"previous_output":0}},"previous_output":{result},"failure":{failure}}}}}"#
    );
    std::fs::write(folder.join("execution.json"), text).unwrap();
}

async fn announced(world: &mut World) -> Value {
    let message = tokio::time::timeout(Duration::from_secs(2), world.announcements.recv()).await;
    match message.unwrap().unwrap() {
        HostMessage::Event { topic, data, .. } => {
            assert_eq!(topic.as_str(), "terminals");
            data
        }
        other => panic!("not an event: {other:?}"),
    }
}

/// A page's connection that attaches to `session` with a terminal of this size: what the session
/// sends to it, and its first message there.
async fn attach(world: &World, session: &str, cols: u16, rows: u16) -> (Arc<dyn Sink>, Value) {
    let (mut client, host) = link_pair();
    let sink = ChannelSink::sink(host.outgoing.clone());
    let mut handlers = Handlers::new();
    terminal_handlers(
        &mut handlers,
        world.sessions.clone(),
        "local".into(),
        sink.clone(),
    );
    let mut options = ServeOptions::new(handlers, capabilities());
    options.on_stream = Some(terminal_stream(
        world.sessions.clone(),
        "local".into(),
        sink.clone(),
    ));
    serve(host, options);
    tokio::time::sleep(Duration::from_millis(20)).await;
    client
        .outgoing
        .send(ClientMessage::Request {
            id: "1".into(),
            name: "terminal.attach".into(),
            params: json!({ "session": session, "cols": cols, "rows": rows }),
        })
        .unwrap();
    loop {
        match client.incoming.recv().await.unwrap() {
            HostMessage::Stream { data, .. } => return (sink, Value::Object(data)),
            _ => continue,
        }
    }
}

const RESULT: &str =
    r#"{"outcome":"Done","summary":"a } \" , b","data":{"ratio":1.0,"big":1.50E+3,"list":[1,2]}}"#;

// ---- The run --------------------------------------------------------------------------------------

#[tokio::test]
async fn runs_in_a_terminal_with_the_arguments_an_id_and_the_dialog_environment() {
    let world = world().await;
    let (answer, run, id) = begin(&world, &run_with(&[]), None).await;
    assert_eq!(run.file, "synapse-pipeline");
    assert!(
        id.len() == 13 && id.starts_with("exec-") && id[5..].bytes().all(|b| b.is_ascii_hexdigit())
    );
    assert_eq!(run.args, run_with(&["--id", &id]));
    assert_eq!(run.cwd, world.dir.path().to_string_lossy());
    assert_eq!(run.env["FROM_APP"], "yes");
    assert_eq!(
        run.env["SYNAPSE_PIPELINE_WORK_DIR"],
        world.work.to_string_lossy()
    );
    for name in [
        "SYNAPSE_DESKTOP_AGENT",
        "SYNAPSE_DESKTOP_RUNS",
        "SYNAPSE_DESKTOP_RUNS_TOKEN",
    ] {
        assert!(!run.env.contains_key(name), "{name}");
    }
    record(&world, &id, "completed", RESULT, Value::Null);
    run.pty.end(0);
    assert_eq!(
        answer.body().await,
        json!({ "code": 0, "stdout": format!("{RESULT}\n"), "stderr": "" })
    );
}

#[tokio::test]
async fn keeps_an_id_that_was_given() {
    let world = world().await;
    let (_answer, run, id) = begin(&world, &run_with(&["--id", "mine"]), None).await;
    assert_eq!(id, "mine");
    assert_eq!(run.args, run_with(&["--id", "mine"]));
}

#[tokio::test]
async fn writes_what_came_on_standard_input_to_a_file() {
    let world = world().await;
    for option in ["--input", "--data"] {
        let args = run_with(&[option, "-", "--name", "-"]);
        let (_answer, run, _) = begin(&world, &args, Some(r#"{"a": 1}"#)).await;
        let value = |name: &str| {
            let at = run.args.iter().position(|a| a == name).unwrap();
            run.args[at + 1].clone()
        };
        assert_ne!(value(option), "-");
        assert_eq!(
            std::fs::read_to_string(value(option)).unwrap(),
            r#"{"a": 1}"#
        );
        assert_eq!(value("--name"), "-");
    }
}

#[tokio::test]
async fn gives_the_failure_line_of_a_failed_run() {
    let world = world().await;
    let (answer, run, id) = begin(&world, &run_with(&[]), None).await;
    let failure =
        json!({ "kind": "quota_exhausted", "step": "Fix", "message": "used up", "reset": "5pm" });
    record(&world, &id, "failed", "null", failure);
    run.pty.end(1);
    assert_eq!(
        answer.body().await,
        json!({
            "code": 1,
            "stdout": "",
            "stderr": "error: step Fix failed: quota_exhausted: used up (resets at 5pm)\n",
        })
    );
}

#[tokio::test]
async fn gives_what_the_terminal_showed_when_the_command_made_no_record() {
    let world = world().await;
    let (answer, run, _) = begin(&world, &run_with(&[]), None).await;
    run.pty
        .print("error: there is no pipeline named Absent\r\n");
    run.pty.end(2);
    assert_eq!(
        answer.body().await,
        json!({ "code": 2, "stdout": "", "stderr": "error: there is no pipeline named Absent\n" })
    );
}

#[tokio::test]
async fn gives_a_wrapped_line_as_one_and_the_lines_above_the_screen() {
    let world = world().await;
    let (answer, run, _) = begin(&world, &run_with(&[]), None).await;
    let long = format!("{}{}", "a ".repeat(100), "end");
    let lines: Vec<String> = (0..50).map(|n| format!("line {n}")).collect();
    let shown = format!("{long}\n\n{}\n", lines.join("\n"));
    run.pty.print(&format!(
        "{}\r\n\r\n",
        shown.trim_end().replace('\n', "\r\n")
    ));
    run.pty.end(1);
    let shown = format!("{long}\n\n{}\n", lines.join("\n"));
    assert_eq!(answer.body().await["stderr"], json!(shown));
}

#[tokio::test]
async fn does_not_give_the_record_of_another_run_for_an_id_that_was_taken() {
    let world = world().await;
    record(&world, "taken", "completed", RESULT, Value::Null);
    let (answer, run, _) = begin(&world, &run_with(&["--id", "taken"]), None).await;
    run.pty.print("error: execution taken already exists\r\n");
    run.pty.end(1);
    let body = answer.body().await;
    assert_eq!(body["stdout"], "");
    assert_eq!(body["stderr"], "error: execution taken already exists\n");
}

#[tokio::test]
async fn tells_a_continued_run_that_went_on_from_one_that_was_refused() {
    let mut world = world().await;
    let failure = json!({ "kind": "execution_error", "step": "Fix", "message": "before" });
    record(&world, "held", "failed", "null", failure);
    let events = world.work.join("pipelines/held/events.jsonl");
    std::fs::write(&events, "{\"kind\":\"run.continued\"}\n").unwrap();
    let args: Vec<String> = ["run", "--continue", "held", "--interactive"]
        .map(String::from)
        .to_vec();

    let (answer, run, _) = begin(&world, &args, None).await;
    assert_eq!(run.args, args);
    run.pty.print("error: refused\r\n");
    run.pty.end(1);
    assert_eq!(answer.body().await["stderr"], "error: refused\n");
    announced(&mut world).await;

    let (answer, run, _) = begin(&world, &args, None).await;
    std::fs::write(&events, "{\"kind\":\"run.continued\"}\n".repeat(2)).unwrap();
    run.pty.end(1);
    assert_eq!(
        answer.body().await["stderr"],
        "error: step Fix failed: execution_error: before\n"
    );
    let info = announced(&mut world).await;
    assert_eq!(info["pipeline"], "Recorded");
    assert_eq!(info["executionId"], "held");
}

#[tokio::test]
async fn does_not_exit_with_0_for_a_run_that_did_not_complete() {
    let mut world = world().await;
    let (answer, _run, id) = begin(&world, &run_with(&[]), None).await;
    record(&world, &id, "running", "null", Value::Null);
    let session = announced(&mut world).await["session"]
        .as_str()
        .unwrap()
        .to_string();
    world.sessions.close(&session, "local").unwrap();
    assert_eq!(
        answer.body().await,
        json!({
            "code": 1,
            "stdout": "",
            "stderr": format!("error: run {id} ended before it finished\n"),
        })
    );
}

#[tokio::test]
async fn leaves_the_run_going_when_the_caller_goes_away() {
    let world = world().await;
    let (answer, run, _) = begin(&world, &run_with(&[]), None).await;
    drop(answer);
    tokio::time::sleep(Duration::from_millis(30)).await;
    assert_eq!(world.sessions.list("local")[0].exited, None);
    run.pty.end(0);
    tokio::time::sleep(Duration::from_millis(30)).await;
    assert_eq!(world.sessions.list("local")[0].exited, Some(0));
}

// ---- Its session ----------------------------------------------------------------------------------

#[tokio::test]
async fn is_announced_and_listed_with_its_pipeline_and_execution_id() {
    let mut world = world().await;
    let (_answer, _run, id) = begin(&world, &run_with(&[]), None).await;
    let info = announced(&mut world).await;
    let expected = json!({
        "kind": "Pipeline", "pipeline": "Sample", "executionId": id, "title": "Sample",
        "cwd": world.dir.path(),
    });
    for (name, value) in expected.as_object().unwrap() {
        assert_eq!(&info[name], value, "{name}");
    }
    let listed = world.sessions.list("local");
    assert_eq!(listed.len(), 1);
    assert_eq!(serde_json::to_value(&listed[0]).unwrap(), info);
}

#[tokio::test]
async fn expires_when_no_page_holds_it_and_not_while_one_is_attached() {
    let mut world = world().await;
    let (_answer, run, _) = begin(&world, &run_with(&[]), None).await;
    let session = announced(&mut world).await["session"]
        .as_str()
        .unwrap()
        .to_string();
    {
        let expiries = world.expiries.lock().unwrap();
        assert_eq!(expiries.len(), 1);
        assert_eq!(expiries[0].after, DETACHED_TTL);
        assert!(!expiries[0].cancelled.load(Ordering::SeqCst));
    }

    run.pty.print("asking");
    let (sink, snapshot) = attach(&world, &session, 80, 24).await;
    assert_eq!(snapshot["type"], "snapshot");
    assert!(snapshot["data"].as_str().unwrap().contains("asking"));
    assert!(world.expiries.lock().unwrap()[0]
        .cancelled
        .load(Ordering::SeqCst));

    world.sessions.detach_all(&sink);
    let action = world
        .expiries
        .lock()
        .unwrap()
        .last_mut()
        .unwrap()
        .action
        .take()
        .unwrap();
    action();
    assert!(world.sessions.list("local").is_empty());
}

#[tokio::test]
async fn a_page_smaller_than_the_terminal_is_shown_its_newest_lines() {
    let mut world = world().await;
    let (_answer, run, _) = begin(&world, &run_with(&[]), None).await;
    let session = announced(&mut world).await["session"]
        .as_str()
        .unwrap()
        .to_string();
    for line in 1..=30 {
        run.pty.print(&format!("line {line}\r\n"));
    }
    run.pty.print("asking");
    let (_sink, snapshot) = attach(&world, &session, 80, 24).await;
    let data = snapshot["data"].as_str().unwrap();
    assert!(data.contains("line 1\r\n") && data.contains("line 30\r\nasking"));
}

#[tokio::test]
async fn a_tab_is_told_where_its_runs_go_and_a_run_terminal_is_not() {
    let world = world().await;
    let (client, host) = link_pair();
    let sink = ChannelSink::sink(host.outgoing.clone());
    drop(client);
    for (kind, pipeline) in [("Shell", Value::Null), ("Pipeline", json!("Sample"))] {
        let mut params = json!({
            "session": kind, "title": kind, "kind": kind, "cwd": world.dir.path(),
            "cols": 80, "rows": 24,
        });
        if !pipeline.is_null() {
            params["pipeline"] = pipeline;
        }
        let params = serde_json::from_value(params).unwrap();
        world
            .sessions
            .start(params, "local", sink.clone())
            .await
            .unwrap();
    }
    let spawned = world.spawned.lock().unwrap();
    assert_eq!(
        spawned[0].env["SYNAPSE_DESKTOP_RUNS"],
        "http://127.0.0.1:7/agent-runs"
    );
    assert_eq!(spawned[0].env["SYNAPSE_DESKTOP_RUNS_TOKEN"], "tab-token");
    assert!(!spawned[1].env.contains_key("SYNAPSE_DESKTOP_RUNS"));
    assert!(!spawned[1].env.contains_key("SYNAPSE_DESKTOP_RUNS_TOKEN"));
}

// ---- Refusals -------------------------------------------------------------------------------------

#[tokio::test]
async fn refuses_with_400_what_is_no_interactive_run() {
    let world = world().await;
    let here = json!(world.dir.path());
    let cases = [
        ("another command", json!({ "args": ["list"], "cwd": &here })),
        (
            "a run without --interactive",
            json!({ "args": ["run", "Sample"], "cwd": &here }),
        ),
        (
            "--interactive as a value",
            json!({ "args": ["run", "Sample", "--name", "--interactive"], "cwd": &here }),
        ),
        (
            "an id that is a path",
            json!({ "args": run_with(&["--id", "../x"]), "cwd": &here }),
        ),
        ("a relative folder", json!({ "args": RUN, "cwd": "here" })),
        (
            "a folder that is not there",
            json!({ "args": RUN, "cwd": "/not/there" }),
        ),
        ("no arguments", json!({ "cwd": &here })),
    ];
    for (what, body) in cases {
        let mut answer = post(&world, body).await;
        assert_eq!(answer.status().await, 400, "{what}");
        assert!(answer.body().await["error"].is_string(), "{what}");
    }
    let large = "x".repeat(8 * 1024 * 1024);
    let mut answer = post(&world, json!({ "args": RUN, "cwd": &here, "input": large })).await;
    assert_eq!(answer.status().await, 400);
    assert_eq!(answer.body().await["error"], "the input is too large");
    assert!(world.spawned.lock().unwrap().is_empty());
}

#[tokio::test]
async fn refuses_a_wrong_token_another_method_and_another_path() {
    let world = world().await;
    let body = json!({ "args": RUN, "cwd": world.dir.path() }).to_string();
    let token = world.token.clone();
    for (method, path, token, status) in [
        ("POST", "/agent-runs", "tab", 401),
        ("GET", "/agent-runs", token.as_str(), 405),
        ("POST", "/links", token.as_str(), 404),
    ] {
        let mut answer = request(&world, method, path, token, &body).await;
        assert_eq!(answer.status().await, status, "{method} {path}");
    }
    assert!(world.spawned.lock().unwrap().is_empty());
}

#[tokio::test]
async fn refuses_with_409_when_too_many_terminals_are_open_or_the_program_cannot_start() {
    let mut world = world().await;
    let body = json!({ "args": RUN, "cwd": world.dir.path() });
    world.max_terminals.store(0, Ordering::SeqCst);
    let mut answer = post(&world, body.clone()).await;
    assert_eq!(answer.status().await, 409);
    assert_eq!(
        answer.body().await,
        json!({ "error": "too many terminals are open" })
    );
    world.max_terminals.store(8, Ordering::SeqCst);
    world.fail_spawn.store(true, Ordering::SeqCst);
    assert_eq!(post(&world, body).await.status().await, 409);
    assert!(world.announcements.try_recv().is_err());
}
