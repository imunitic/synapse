//! What the `synapse-pipeline` wrapper does with an agent's interactive run: it has the app run it,
//! through `POST /agent-runs` (see `agent_runs`), waits for the run and gives what the app answers
//! as the command's own output and exit code.

use crate::agent_runs::{read_args, WITH_VALUE};
use crate::open_command::endpoint;
use serde::Deserialize;
use serde_json::json;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::time::Duration;

/// How long the app has to take a connection before the CLI runs the command itself.
const REACH_WAIT: Duration = Duration::from_secs(3);

/// Set by Codex in a sandbox that has no network.
const CODEX_NO_NETWORK: &str = "CODEX_SANDBOX_NETWORK_DISABLED";

const CODEX_BLOCKED: &str = "\
Codex's sandbox blocks the network, so this run cannot reach Synapse Desktop, and its agents
could not reach their models. No run was started.

Run the command outside the sandbox (approve it when Codex asks), or allow network access in
Codex's config.toml (~/.codex/config.toml) and start Codex again:

  [sandbox_workspace_write]
  network_access = true";

const BLOCKED: &str = "\
not allowed to connect to Synapse Desktop, most likely because a sandbox blocks the network.
No run was started. Run the command outside the sandbox, or allow the sandbox network access.";

/// What to say when the app cannot be reached because a sandbox is in the way. None when it is
/// not there for another reason, such as not running.
fn blocked(why: &std::io::Error) -> Option<&'static str> {
    if std::env::var_os(CODEX_NO_NETWORK).is_some_and(|v| v == "1") {
        Some(CODEX_BLOCKED)
    } else if why.kind() == std::io::ErrorKind::PermissionDenied {
        Some(BLOCKED)
    } else {
        None
    }
}

/// Where the app takes runs, from `SYNAPSE_DESKTOP_RUNS` and `SYNAPSE_DESKTOP_RUNS_TOKEN`.
pub struct App<'a> {
    pub address: &'a str,
    pub token: &'a str,
}

#[derive(Deserialize)]
struct Outcome {
    code: i32,
    stdout: String,
    stderr: String,
}

#[derive(Deserialize)]
struct Refusal {
    error: String,
}

/// Whether the arguments read standard input, as `--input -` and `--data -` do.
fn reads_input(args: &[String]) -> bool {
    let mut rest = args.iter();
    while let Some(arg) = rest.next() {
        if WITH_VALUE.contains(&arg.as_str()) {
            let value = rest.next();
            if (arg == "--input" || arg == "--data") && value.is_some_and(|v| v == "-") {
                return true;
            }
        }
    }
    false
}

/// Hands the command to the app and gives the exit code. None when the command is no interactive
/// run or the app cannot be reached: the CLI then runs it, and standard input has not been read.
/// A sandbox that keeps the app out of reach, and any failure once the app is reached, is said on
/// standard error and is the command's own.
pub fn hand_over(args: &[String], cwd: &str, app: &App) -> Option<i32> {
    read_args(args)?;
    let (authority, path, socket) = endpoint(app.address).ok()?;
    let reach = || TcpStream::connect_timeout(&socket, REACH_WAIT);
    // Reading the input can take longer than the app waits for a request on an open connection.
    match reach() {
        Ok(connection) => drop(connection),
        Err(why) => {
            let message = blocked(&why)?;
            eprintln!("synapse-pipeline: {message}");
            return Some(1);
        }
    }
    Some(
        match ask(args, cwd, app.token, &authority, &path, &socket) {
            Ok(outcome) => {
                // A caller that has closed a stream still gets the exit code.
                let _ = std::io::stdout().write_all(outcome.stdout.as_bytes());
                let _ = std::io::stdout().flush();
                let _ = std::io::stderr().write_all(outcome.stderr.as_bytes());
                outcome.code
            }
            Err(why) => {
                eprintln!("synapse-pipeline: {why}");
                1
            }
        },
    )
}

fn ask(
    args: &[String],
    cwd: &str,
    token: &str,
    authority: &str,
    path: &str,
    socket: &SocketAddr,
) -> Result<Outcome, String> {
    let mut body = json!({ "args": args, "cwd": cwd });
    if reads_input(args) {
        let input = std::io::read_to_string(std::io::stdin())
            .map_err(|why| format!("cannot read standard input: {why}"))?;
        body["input"] = input.into();
    }
    let body = body.to_string();
    let mut stream = TcpStream::connect_timeout(socket, REACH_WAIT)
        .map_err(|why| format!("the app cannot be reached any more: {why}"))?;
    let head = format!(
        "POST {path} HTTP/1.1\r\nhost: {authority}\r\nauthorization: Bearer {token}\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
        body.len()
    );
    stream
        .write_all(head.as_bytes())
        .and_then(|()| stream.write_all(body.as_bytes()))
        .map_err(|why| format!("the app did not take the run: {why}"))?;

    let mut answer = BufReader::new(stream);
    let (status, chunked) =
        read_head(&mut answer).map_err(|why| format!("the app did not answer: {why}"))?;
    let body = read_body(&mut answer, chunked);
    if status != 200 {
        let why = body
            .ok()
            .and_then(|body| serde_json::from_slice::<Refusal>(&body).ok())
            .map_or_else(|| format!("it answered {status}"), |refusal| refusal.error);
        return Err(format!("the app refused the run: {why}"));
    }
    body.ok()
        .and_then(|body| serde_json::from_slice(&body).ok())
        .ok_or_else(|| {
            "the connection to the app was lost; the run it started may still be going".to_string()
        })
}

fn read_line(from: &mut impl BufRead) -> std::io::Result<String> {
    let mut line = String::new();
    if from.read_line(&mut line)? == 0 || !line.ends_with('\n') {
        return Err(std::io::ErrorKind::UnexpectedEof.into());
    }
    line.truncate(line.trim_end().len());
    Ok(line)
}

/// The status of the response and whether its body is chunked.
fn read_head(from: &mut impl BufRead) -> std::io::Result<(u16, bool)> {
    let status = read_line(from)?
        .split(' ')
        .nth(1)
        .and_then(|status| status.parse().ok())
        .ok_or(std::io::ErrorKind::InvalidData)?;
    let mut chunked = false;
    loop {
        let line = read_line(from)?.to_ascii_lowercase();
        if line.is_empty() {
            return Ok((status, chunked));
        }
        if let Some(value) = line.strip_prefix("transfer-encoding:") {
            chunked = value.trim() == "chunked";
        }
    }
}

/// The body, whole: a chunked one that ends before its last chunk is an error. One that is not
/// chunked ends with the connection.
fn read_body(from: &mut impl BufRead, chunked: bool) -> std::io::Result<Vec<u8>> {
    let mut body = Vec::new();
    if !chunked {
        from.read_to_end(&mut body)?;
        return Ok(body);
    }
    loop {
        let size = u64::from_str_radix(&read_line(from)?, 16)
            .map_err(|_| std::io::ErrorKind::InvalidData)?;
        if size == 0 {
            return Ok(body);
        }
        if from.take(size).read_to_end(&mut body)? as u64 != size {
            return Err(std::io::ErrorKind::UnexpectedEof.into());
        }
        read_line(from)?;
    }
}
