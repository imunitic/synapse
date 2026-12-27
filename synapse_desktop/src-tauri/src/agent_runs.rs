//! An interactive run an agent in one of the host's tabs asks for: its `synapse-pipeline` posts the
//! arguments to `/agent-runs` with the runs token, and the host runs them in a terminal of its own.
//! The answer is what the command would have given: the exit code, and the result or the failure line
//! read from the run record. Its status and headers go as soon as the run has its terminal, the body,
//! chunked, when the run ends. A caller that goes away leaves the run going. The node host does the
//! same in `server/agent-runs.ts`.
//!
//! The runs token lets its holder start an interactive run and nothing else.

use crate::config::load_config;
use crate::dispatch::HostError;
use crate::protocol::ErrorCode;
use crate::terminal::{draw_run_id, random_hex, Ending, Sessions, StartedRun};
use crate::terminal_links::{self, read_head, Head};
use serde::{Deserialize, Serialize};
use serde_json::value::RawValue;
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::oneshot;

const PATH: &str = "/agent-runs";

/// The arguments and the input together.
const MAX_BODY_BYTES: usize = 8 * 1024 * 1024;

/// The options of `synapse-pipeline run` that take the argument after them as their value.
pub(crate) const WITH_VALUE: [&str; 11] = [
    "--input",
    "--data",
    "--parent",
    "--depth",
    "--wait-limit",
    "--id",
    "--continue",
    "--name",
    "--harness",
    "--model",
    "--effort",
];

/// The variables a shell or harness tab gets, so that an agent's run in it reaches the host.
pub fn environment(address: &str, token: &str) -> BTreeMap<String, String> {
    BTreeMap::from([
        (
            "SYNAPSE_DESKTOP_RUNS".to_string(),
            format!("http://{address}{PATH}"),
        ),
        ("SYNAPSE_DESKTOP_RUNS_TOKEN".to_string(), token.to_string()),
    ])
}

/// The listener agents' runs are asked on, bound before the host is made, which gives its address to
/// the tabs.
pub struct Listening {
    listener: std::net::TcpListener,
    address: String,
    token: String,
}

/// Binds a listener on a port of its own on `127.0.0.1`, with a new token.
pub fn listen() -> std::io::Result<Listening> {
    let listener = std::net::TcpListener::bind(("127.0.0.1", 0))?;
    listener.set_nonblocking(true)?;
    let address = listener.local_addr()?.to_string();
    Ok(Listening {
        listener,
        address,
        token: terminal_links::new_token(),
    })
}

impl Listening {
    /// The variables that give a terminal the address of `/agent-runs` and the runs token.
    pub fn environment(&self) -> BTreeMap<String, String> {
        environment(&self.address, &self.token)
    }

    /// Answers `POST /agent-runs` until the host ends, running what is asked in terminals of
    /// `sessions` that belong to `owner`. A wrong token is 401, a body that is no interactive run
    /// 400, and a run the state of the host does not allow 409, each with `{"error": "<why>"}`.
    pub async fn serve(self, sessions: Sessions, owner: String) {
        let listener = match TcpListener::from_std(self.listener) {
            Ok(listener) => listener,
            Err(error) => {
                eprintln!("agent runs: {error}");
                return;
            }
        };
        let runs = Arc::new(Runs {
            sessions,
            owner,
            token: self.token,
        });
        while let Ok((stream, _)) = listener.accept().await {
            let runs = runs.clone();
            tokio::spawn(async move {
                let _ = connection(stream, &runs).await;
            });
        }
    }
}

struct Runs {
    sessions: Sessions,
    owner: String,
    token: String,
}

#[derive(Deserialize)]
struct Asked {
    args: Vec<String>,
    cwd: String,
    input: Option<String>,
}

/// What the command gives for its run.
#[derive(Serialize)]
struct Outcome {
    code: i32,
    stdout: String,
    stderr: String,
}

/// What the host needs of the arguments of `run --interactive`.
#[derive(Default)]
pub(crate) struct RunArgs {
    pipeline: Option<String>,
    id: Option<String>,
    continued: Option<String>,
}

/// None for any other command. The program checks everything else and says what it refuses in the
/// run's terminal.
pub(crate) fn read_args(args: &[String]) -> Option<RunArgs> {
    if args.first().map(String::as_str) != Some("run") {
        return None;
    }
    let mut read = RunArgs::default();
    let mut interactive = false;
    let mut rest = args[1..].iter();
    while let Some(arg) = rest.next() {
        if arg == "--interactive" {
            interactive = true;
        } else if WITH_VALUE.contains(&arg.as_str()) {
            let value = rest.next().cloned();
            match arg.as_str() {
                "--id" => read.id = value,
                "--continue" => read.continued = value,
                _ => {}
            }
        } else if !arg.starts_with("--") {
            read.pipeline = Some(arg.clone());
        }
    }
    interactive.then_some(read)
}

fn is_run_id(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// What of a run record is read.
#[derive(Deserialize)]
struct Summary {
    pipeline: Option<String>,
    status: String,
    state: State,
}

#[derive(Deserialize)]
struct State {
    failure: Option<Failure>,
}

#[derive(Deserialize)]
struct Failure {
    kind: String,
    step: String,
    message: String,
    reset: Option<String>,
}

struct Record {
    text: String,
    summary: Summary,
}

/// The record of a run, none when there is none that can be read.
async fn record_of(folder: &Path) -> Option<Record> {
    let text = tokio::fs::read_to_string(folder.join("execution.json"))
        .await
        .ok()?;
    let summary = serde_json::from_str(&text).ok()?;
    Some(Record { text, summary })
}

/// What the events of a run have after their first `from` bytes.
async fn events_after(folder: &Path, from: usize) -> String {
    let events = tokio::fs::read(folder.join("events.jsonl"))
        .await
        .unwrap_or_default();
    String::from_utf8_lossy(events.get(from..).unwrap_or_default()).into_owned()
}

/// The text of the member `key` of the object `json` is, as it is written there, so that a result is
/// given as the program prints it: a number keeps its form.
fn raw_member<'a>(json: &'a str, key: &str) -> Option<&'a str> {
    let members: HashMap<String, &'a RawValue> = serde_json::from_str(json).ok()?;
    members.get(key).map(|value| value.get())
}

/// What the command gives for a run that ended: `record` is none when the command made or continued
/// none, which is when it refused and said why in its terminal.
async fn outcome_of(id: &str, record: Option<&Path>, ending: Ending) -> Outcome {
    let held = match record {
        Some(folder) => record_of(folder).await,
        None => None,
    };
    let Some(held) = held else {
        return Outcome {
            code: ending.code,
            stdout: String::new(),
            stderr: ending.screen,
        };
    };
    let Summary { status, state, .. } = &held.summary;
    if status == "completed" && ending.code == 0 {
        let result =
            raw_member(&held.text, "state").and_then(|state| raw_member(state, "previous_output"));
        return Outcome {
            code: 0,
            stdout: format!("{}\n", result.unwrap_or("null")),
            stderr: String::new(),
        };
    }
    // A program that was ended by a signal can exit with 0.
    let code = if ending.code == 0 { 1 } else { ending.code };
    let line = match &state.failure {
        Some(failure) if status == "failed" => {
            let reset = failure
                .reset
                .as_deref()
                .filter(|reset| !reset.is_empty())
                .map(|reset| format!(" (resets at {reset})"))
                .unwrap_or_default();
            format!(
                "error: step {} failed: {}: {}{reset}\n",
                failure.step, failure.kind, failure.message
            )
        }
        _ => format!("error: run {id} ended before it finished\n"),
    };
    Outcome {
        code,
        stdout: String::new(),
        stderr: line,
    }
}

/// A run that has its terminal, and what its outcome is made from.
struct Running {
    ended: oneshot::Receiver<Ending>,
    id: String,
    record: PathBuf,
    /// Whether the command continues a run, and how long its events were before it.
    continued: bool,
    known: usize,
    /// There was a record of the run before the command.
    before: bool,
}

impl Running {
    /// None when the host ends before it hears how the run did.
    async fn outcome(self) -> Option<Outcome> {
        let ending = self.ended.await.ok()?;
        // A record that was there is another run's, unless this command continued it.
        let own = if self.continued {
            events_after(&self.record, self.known)
                .await
                .contains("\"run.continued\"")
        } else {
            !self.before
        };
        let record = own.then_some(self.record.as_path());
        Some(outcome_of(&self.id, record, ending).await)
    }
}

async fn start(asked: Asked, runs: &Runs) -> Result<Running, HostError> {
    let read = read_args(&asked.args)
        .ok_or_else(|| HostError::bad_request("only run --interactive is taken"))?;
    let given = read.continued.clone().or(read.id);
    if given.as_deref().is_some_and(|id| !is_run_id(id)) {
        return Err(HostError::bad_request(
            "a run id is 1 to 64 letters, digits, _ or -",
        ));
    }
    let deps = runs.sessions.deps();
    let config = load_config(&deps.config_file, &deps.environment)?;
    let work_dir = config
        .work_dir
        .ok_or_else(|| HostError::conflict("no work directory is set"))?;
    let mut args = asked.args;
    let id = given.clone().unwrap_or_else(draw_run_id);
    if given.is_none() {
        args.extend(["--id".to_string(), id.clone()]);
    }
    let record = Path::new(&work_dir).join("pipelines").join(&id);
    let before = record_of(&record).await;
    let known = tokio::fs::metadata(record.join("events.jsonl"))
        .await
        .map(|found| found.len() as usize)
        .unwrap_or(0);
    let continued = read.continued.is_some();
    let had_record = before.is_some();
    let pipeline = if continued {
        before.and_then(|record| record.summary.pipeline)
    } else {
        read.pipeline
    };
    let title = pipeline
        .as_deref()
        .filter(|name| !name.is_empty())
        .unwrap_or(&id)
        .chars()
        .take(100)
        .collect();
    let ended = runs
        .sessions
        .start_run(
            StartedRun {
                session: format!("agent-{}", random_hex(8)),
                title,
                cwd: asked.cwd,
                pipeline,
                args,
                input: asked.input,
                execution_id: id.clone(),
            },
            &runs.owner,
        )
        .await?;
    Ok(Running {
        ended,
        id,
        record,
        continued,
        known,
        before: had_record,
    })
}

/// Reads the `length` bytes of a body, keeping them when `keep`; `read` is what came with the head.
async fn body_of(
    stream: &mut TcpStream,
    read: Vec<u8>,
    length: usize,
    keep: bool,
) -> std::io::Result<Vec<u8>> {
    let mut seen = read.len();
    let mut body = if keep { read } else { Vec::new() };
    let mut buffer = [0u8; 16 * 1024];
    while seen < length {
        let count = stream.read(&mut buffer).await?;
        if count == 0 {
            break;
        }
        seen += count;
        if keep {
            body.extend_from_slice(&buffer[..count]);
        }
    }
    body.truncate(length);
    Ok(body)
}

async fn answer(stream: &mut TcpStream, status: u16, why: &str) -> std::io::Result<()> {
    let reason = match status {
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        _ => "Internal Server Error",
    };
    let body = serde_json::json!({ "error": why }).to_string();
    let response = format!(
        "HTTP/1.1 {status} {reason}\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(response.as_bytes()).await?;
    stream.shutdown().await
}

/// What refuses a request before its body is looked at.
fn refusal(head: &Head, token: &str) -> Option<(u16, &'static str)> {
    if head.path != PATH {
        Some((404, "not found"))
    } else if head.method != "POST" {
        Some((405, "only POST"))
    } else if head.authorization.as_deref() != Some(&format!("Bearer {token}")) {
        Some((401, "not allowed"))
    } else if head.length > MAX_BODY_BYTES {
        Some((400, "the input is too large"))
    } else {
        None
    }
}

async fn connection(mut stream: TcpStream, runs: &Runs) -> std::io::Result<()> {
    let mut head = match read_head(&mut stream).await? {
        Ok(head) => head,
        Err(status) => return answer(&mut stream, status, "bad request").await,
    };
    let refused = refusal(&head, &runs.token);
    let read = std::mem::take(&mut head.rest);
    // Read even when refused, so that the caller gets the answer and not a reset.
    let body = body_of(&mut stream, read, head.length, refused.is_none()).await?;
    if let Some((status, why)) = refused {
        return answer(&mut stream, status, why).await;
    }
    let asked = serde_json::from_str::<Asked>(&String::from_utf8_lossy(&body))
        .ok()
        .filter(|asked| asked.cwd.len() <= 4096 && Path::new(&asked.cwd).is_absolute());
    let Some(asked) = asked else {
        return answer(&mut stream, 400, "not a run").await;
    };
    let running = match start(asked, runs).await {
        Ok(running) => running,
        Err(error) => {
            let status = match error.code {
                ErrorCode::BadRequest => 400,
                ErrorCode::Internal => {
                    eprintln!("agent runs: {}", error.message);
                    return answer(&mut stream, 500, "the run could not be started").await;
                }
                _ => 409,
            };
            return answer(&mut stream, status, &error.message).await;
        }
    };
    stream
        .write_all(b"HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ntransfer-encoding: chunked\r\nconnection: close\r\n\r\n")
        .await?;
    stream.flush().await?;
    // Without its last chunk, a connection that is closed says the answer is lost.
    if let Some(outcome) = running.outcome().await {
        let body = serde_json::to_string(&outcome).map_err(std::io::Error::other)?;
        let chunk = format!("{:x}\r\n{body}\r\n0\r\n\r\n", body.len());
        stream.write_all(chunk.as_bytes()).await?;
    }
    stream.shutdown().await
}
