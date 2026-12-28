//! What `synapse-open` does: it builds a link of the app, `synapse://...`, from its arguments and
//! has the system open it. The app reads the link in `web/domain/app-link.ts`.

use std::io::{Read, Seek};
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// The longest link the system opens. Windows hands a link on through its shell, which allows about
/// 2 048 characters. The app itself reads no link longer than the other limit.
pub const LINK_LIMIT: usize = if cfg!(windows) { 2_000 } else { 100_000 };

/// As many as the app takes for the name of a run, counted as it counts them, in UTF-16 units.
const MAX_NAME_LENGTH: usize = 120;

/// What the arguments ask for.
#[derive(Debug, PartialEq)]
pub enum Asked {
    Help,
    Print(String),
    Open(String),
}

/// Why the arguments give no link.
#[derive(Debug, PartialEq)]
pub struct Refused {
    /// The exit code: 2 for wrong usage, 1 for anything else.
    pub code: i32,
    pub message: String,
}

pub const USAGE: &str = "\
usage: synapse-open <kind> <value> [--print]
       synapse-open run <pipeline> [--input <file>|-] [--name <text>] [--folder <path>]
                    [--without-terminal] [--print]

Shows something in Synapse Desktop. It only shows: nothing is started or changed.

  note <id or path>   a note of the vault; <id>#<heading> scrolls it to a heading,
                      named by its path below the title, such as Approach::Notes
  execution <id>      a run
  pipeline <name>     a pipeline
  view <id>           a view of the vault
  report <id>         a report of the vault
  schema <id>         a note schema, such as vault-task-note/v1
  run <pipeline>      the dialog that starts a run, filled in; the person starts it

  --input <file>      with run, the JSON input; '-' reads it from standard input
  --name <text>       with run, the name of the run
  --folder <path>     with run, the folder it runs in
  --without-terminal  with run, choose a run without a terminal, whose questions
                      'synapse-pipeline answer' can answer
  --print             print the link and open nothing
  --help              this text
";

fn usage(message: impl Into<String>) -> Refused {
    Refused {
        code: 2,
        message: message.into(),
    }
}

fn failed(message: impl Into<String>) -> Refused {
    Refused {
        code: 1,
        message: message.into(),
    }
}

/// The options of `run`, as they were given.
#[derive(Default)]
struct RunOptions<'a> {
    input: Option<&'a str>,
    name: Option<&'a str>,
    folder: Option<&'a str>,
    without_terminal: bool,
}

/// What the arguments, without the program's name, ask for. A link longer than `limit` is refused.
/// `--folder` is taken from `folder`, and `read` reads the file of `--input`, or standard input for
/// `-`.
pub fn asked(
    args: &[String],
    limit: usize,
    folder: &Path,
    read: &mut dyn FnMut(&str) -> std::io::Result<String>,
) -> Result<Asked, Refused> {
    if args.iter().any(|arg| arg == "--help") {
        return Ok(Asked::Help);
    }
    let Some((kind, rest)) = args.split_first() else {
        return Err(usage("say what to open"));
    };
    if !matches!(
        kind.as_str(),
        "note" | "execution" | "pipeline" | "run" | "view" | "report" | "schema"
    ) {
        return Err(usage(format!("unknown kind '{kind}'")));
    }
    let mut print = false;
    let mut value = None;
    let mut options = RunOptions::default();
    let mut rest = rest.iter();
    while let Some(arg) = rest.next() {
        let option = match arg.as_str() {
            "--print" => {
                print = true;
                continue;
            }
            "--without-terminal" => {
                if kind != "run" {
                    return Err(usage(format!("{arg} is only for run")));
                }
                options.without_terminal = true;
                continue;
            }
            "--input" => &mut options.input,
            "--name" => &mut options.name,
            "--folder" => &mut options.folder,
            _ if arg.starts_with('-') => return Err(usage(format!("unknown option '{arg}'"))),
            _ => {
                if value.replace(arg).is_some() {
                    return Err(usage(format!("unexpected argument '{arg}'")));
                }
                continue;
            }
        };
        if kind != "run" {
            return Err(usage(format!("{arg} is only for run")));
        }
        // An option after it means that its own value was forgotten.
        let given = rest
            .next()
            .filter(|given| !given.is_empty() && !given.starts_with("--"))
            .ok_or_else(|| usage(format!("{arg} needs a value")))?;
        if option.replace(given).is_some() {
            return Err(usage(format!("{arg} is given twice")));
        }
    }
    let named = if kind == "run" { "pipeline" } else { kind };
    let value = value.ok_or_else(|| usage(format!("say which {named} to open")))?;
    if value.is_empty() {
        return Err(usage(format!("the value of {kind} is empty")));
    }
    if value.chars().any(char::is_control) {
        return Err(usage(format!(
            "the value of {kind} has a control character"
        )));
    }

    let query = run_query(&options, folder, read)?;
    // A note's heading goes after a `#`, encoded on its own.
    let target = match (kind.as_str(), value.split_once('#')) {
        ("note", Some((note, heading))) if !note.is_empty() && !heading.is_empty() => {
            format!("{}#{}", encoded(note), encoded(heading))
        }
        _ => encoded(value),
    };
    let link = format!("synapse://{kind}/{target}{query}");
    // An encoded link is ASCII, so its bytes are its characters.
    if link.len() > limit {
        let mut message = format!(
            "the link is {} characters long, and this system opens at most {limit}",
            link.len()
        );
        if options.input.is_some() {
            message.push_str(
                "; give the input a shorter text, or start the run with synapse-pipeline run",
            );
        }
        return Err(failed(message));
    }
    Ok(if print {
        Asked::Print(link)
    } else {
        Asked::Open(link)
    })
}

/// The part of a link for a run from the `?` on; empty when no option was given.
fn run_query(
    options: &RunOptions,
    current: &Path,
    read: &mut dyn FnMut(&str) -> std::io::Result<String>,
) -> Result<String, Refused> {
    // Before the input is read, so that wrong usage does not wait for standard input.
    if let Some(name) = options.name {
        if name.trim().is_empty() {
            return Err(usage("the name is blank"));
        }
        if name.encode_utf16().count() > MAX_NAME_LENGTH {
            return Err(usage(format!(
                "the name is longer than {MAX_NAME_LENGTH} characters"
            )));
        }
        if name.chars().any(char::is_control) {
            return Err(usage("the name has a control character"));
        }
    }

    let mut parameters = Vec::new();
    if let Some(file) = options.input {
        let text = read(file).map_err(|e| failed(format!("--input {file} cannot be read: {e}")))?;
        let input: serde_json::Value = serde_json::from_str(&text)
            .map_err(|e| failed(format!("--input {file} is not JSON: {e}")))?;
        parameters.push(format!("input={}", encoded(&input.to_string())));
    }
    if let Some(name) = options.name {
        parameters.push(format!("name={}", encoded(name)));
    }
    if let Some(folder) = options.folder {
        let path = dunce::canonicalize(current.join(folder))
            .map_err(|e| failed(format!("the folder {folder} cannot be opened: {e}")))?;
        if !path.is_dir() {
            return Err(failed(format!("{folder} is not a folder")));
        }
        let path = path.to_str().ok_or_else(|| {
            failed(format!(
                "the path of the folder {folder} is not Unicode text"
            ))
        })?;
        parameters.push(format!("folder={}", encoded(path)));
    }
    if options.without_terminal {
        parameters.push("terminal=no".into());
    }
    Ok(if parameters.is_empty() {
        String::new()
    } else {
        format!("?{}", parameters.join("&"))
    })
}

/// Percent-encodes every byte that has, or could have, a meaning in a link.
fn encoded(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

/// The system's own way to open a link, started with no command line interpreter.
pub fn opener(link: &str) -> Command {
    let (program, before): (&str, &[&str]) = if cfg!(target_os = "macos") {
        ("/usr/bin/open", &[])
    } else if cfg!(windows) {
        ("rundll32.exe", &["url.dll,FileProtocolHandler"])
    } else {
        ("xdg-open", &[])
    };
    let mut command = Command::new(program);
    command.args(before).arg(link);
    command
}

/// An opener still running after this long is taken to have opened the link: `xdg-open` may last as
/// long as the app it starts.
pub const OPEN_WAIT: Duration = Duration::from_secs(5);

/// Runs an opener and says why it failed. The app it starts can outlive this program, so it gets
/// none of its streams: whoever reads the output of `synapse-open` would wait for the app to end.
pub fn run_opener(mut command: Command, wait: Duration) -> Result<(), String> {
    let program = command.get_program().to_string_lossy().into_owned();
    let mut said = tempfile::tempfile().map_err(|e| e.to_string())?;
    let stderr = said.try_clone().map_err(|e| e.to_string())?;
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(stderr);
    // The app it starts does not end with the terminal's command.
    #[cfg(unix)]
    std::os::unix::process::CommandExt::process_group(&mut command, 0);
    let mut child = command
        .spawn()
        .map_err(|e| format!("{program} could not be run: {e}"))?;

    let started = Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
            break status;
        }
        if started.elapsed() >= wait {
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    if status.success() {
        return Ok(());
    }
    let mut why = Vec::new();
    let _ = said.rewind().and_then(|()| said.read_to_end(&mut why));
    let why = String::from_utf8_lossy(&why);
    Err(match why.trim() {
        "" => format!("{program} failed ({status})"),
        why => format!("{program} failed ({status}): {why}"),
    })
}

/// How long the host has to answer a link before the system's opener is used instead.
pub const HOST_WAIT: Duration = Duration::from_secs(3);

/// The authority, the path and the socket address of an `http://` address.
pub(crate) fn endpoint(address: &str) -> Result<(String, String, std::net::SocketAddr), String> {
    use std::net::ToSocketAddrs;
    let rest = address
        .strip_prefix("http://")
        .ok_or_else(|| format!("{address} is not an http address"))?;
    let (authority, path) = match rest.find('/') {
        Some(at) => (&rest[..at], &rest[at..]),
        None => (rest, "/"),
    };
    let socket = authority
        .to_socket_addrs()
        .map_err(|e| e.to_string())?
        .next()
        .ok_or_else(|| format!("{authority} has no address"))?;
    Ok((authority.to_string(), path.to_string(), socket))
}

/// Sends the link to the host whose terminal this is, at `address` (`http://127.0.0.1:<port>/links`,
/// from `SYNAPSE_DESKTOP_LINKS`) with the links token. True when a page of the app took it; an error
/// says why it was not sent, such as no host answering, and the caller then opens it through the
/// system.
pub fn send_to_host(
    link: &str,
    address: &str,
    token: &str,
    wait: Duration,
) -> Result<bool, String> {
    use std::io::Write;
    use std::net::TcpStream;
    let (authority, path, socket) = endpoint(address)?;
    let mut stream = TcpStream::connect_timeout(&socket, wait).map_err(|e| e.to_string())?;
    stream
        .set_read_timeout(Some(wait))
        .map_err(|e| e.to_string())?;
    stream
        .set_write_timeout(Some(wait))
        .map_err(|e| e.to_string())?;
    let request = format!(
        "POST {path} HTTP/1.1\r\nhost: {authority}\r\nauthorization: Bearer {token}\r\ncontent-type: text/plain\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{link}",
        link.len()
    );
    stream
        .write_all(request.as_bytes())
        .map_err(|e| e.to_string())?;
    let mut response = String::new();
    stream
        .read_to_string(&mut response)
        .map_err(|e| e.to_string())?;
    match response.split(' ').nth(1) {
        Some("200") => Ok(true),
        Some("409") => Ok(false),
        Some(status) => Err(format!("the app answered {status}")),
        None => Err("the app did not answer".into()),
    }
}
