//! The links `synapse-open` builds, what it refuses, and how it has the system open one.

use std::io;
use std::path::Path;
use synapse_desktop_host::open_command::{
    asked, opener, send_to_host, Asked, Refused, HOST_WAIT, LINK_LIMIT,
};

fn ask(args: &[&str]) -> Result<Asked, Refused> {
    ask_in(args, LINK_LIMIT, Path::new("/"), &mut no_input)
}

fn ask_in(
    args: &[&str],
    limit: usize,
    folder: &Path,
    read: &mut dyn FnMut(&str) -> io::Result<String>,
) -> Result<Asked, Refused> {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    asked(&args, limit, folder, read)
}

fn no_input(file: &str) -> io::Result<String> {
    panic!("{file} was read")
}

/// Asks for a run with `input` as what `--input -` reads.
fn ask_with_input(input: &str, limit: usize) -> Result<Asked, Refused> {
    let args = ["run", "Develop_Feature", "--input", "-"];
    ask_in(&args, limit, Path::new("/"), &mut |file| {
        assert_eq!(file, "-");
        Ok(input.into())
    })
}

fn opens(link: &str) -> Result<Asked, Refused> {
    Ok(Asked::Open(link.into()))
}

fn prints(link: &str) -> Result<Asked, Refused> {
    Ok(Asked::Print(link.into()))
}

#[track_caller]
fn refuses(args: &[&str], message: &str) {
    assert_eq!(
        ask(args),
        Err(Refused {
            code: 2,
            message: message.into()
        })
    );
}

#[test]
fn each_kind_has_its_link() {
    assert_eq!(
        ask(&["note", "synapse-001"]),
        opens("synapse://note/synapse-001")
    );
    assert_eq!(
        ask(&["execution", "exec-ace62f72"]),
        opens("synapse://execution/exec-ace62f72")
    );
    assert_eq!(
        ask(&["pipeline", "Develop_Feature"]),
        opens("synapse://pipeline/Develop_Feature")
    );
}

#[test]
fn everything_but_the_plain_characters_is_encoded() {
    assert_eq!(
        ask(&["note", "designs/a b/100% + c&d é.md"]),
        opens("synapse://note/designs%2Fa%20b%2F100%25%20%2B%20c%26d%20%C3%A9.md")
    );
    assert_eq!(ask(&["note", "aZ09-._~"]), opens("synapse://note/aZ09-._~"));
}

#[test]
fn print_goes_before_or_after_the_value() {
    let link = "synapse://note/synapse-001";
    assert_eq!(ask(&["note", "--print", "synapse-001"]), prints(link));
    assert_eq!(ask(&["note", "synapse-001", "--print"]), prints(link));
}

#[test]
fn help_is_given_alone_and_after_a_kind() {
    assert_eq!(ask(&["--help"]), Ok(Asked::Help));
    assert_eq!(ask(&["note", "--help"]), Ok(Asked::Help));
}

#[test]
fn wrong_usage_is_refused_with_code_2() {
    refuses(&[], "say what to open");
    refuses(&["later", "x"], "unknown kind 'later'");
    refuses(&["--print", "note", "x"], "unknown kind '--print'");
    refuses(&["note"], "say which note to open");
    refuses(&["note", "--print"], "say which note to open");
    refuses(&["note", "a", "b"], "unexpected argument 'b'");
    refuses(&["note", "a", "--later"], "unknown option '--later'");
    refuses(&["note", ""], "the value of note is empty");
    refuses(
        &["note", "a\nb"],
        "the value of note has a control character",
    );
}

#[test]
fn a_link_longer_than_the_limit_is_refused_with_code_1() {
    let link = "synapse://note/synapse-001";
    for print in [false, true] {
        let mut args = vec!["note", "synapse-001"];
        if print {
            args.push("--print");
        }
        let ask = |limit| ask_in(&args, limit, Path::new("/"), &mut no_input);
        assert!(ask(link.len()).is_ok());
        assert_eq!(
            ask(link.len() - 1),
            Err(Refused {
                code: 1,
                message: "the link is 26 characters long, and this system opens at most 25".into()
            })
        );
    }
}

#[test]
fn a_run_without_options_has_only_its_pipeline() {
    let link = "synapse://run/Develop_Feature";
    assert_eq!(ask(&["run", "Develop_Feature"]), opens(link));
    assert_eq!(ask(&["run", "Develop_Feature", "--print"]), prints(link));
}

#[test]
fn the_options_of_a_run_are_in_one_order() {
    let root = tempfile::tempdir().unwrap();
    let here = dunce::canonicalize(root.path()).unwrap();
    std::fs::create_dir(here.join("a b")).unwrap();
    let args = [
        "run",
        "--folder",
        "a b",
        "--name",
        "a & b",
        "Develop_Feature",
        "--without-terminal",
        "--input",
        "in.json",
    ];
    let mut read = |file: &str| {
        assert_eq!(file, "in.json");
        Ok("\"x\"".to_string())
    };
    let asked = ask_in(&args, LINK_LIMIT, root.path(), &mut read);
    let Ok(Asked::Open(link)) = asked else {
        panic!("{asked:?}")
    };
    let folder = link
        .strip_prefix("synapse://run/Develop_Feature?input=%22x%22&name=a%20%26%20b&folder=")
        .and_then(|rest| rest.strip_suffix("&terminal=no"))
        .unwrap_or_else(|| panic!("{link}"));
    assert_eq!(folder, encoded_path(&here.join("a b")));
}

/// A path of a temporary folder as a link has it.
fn encoded_path(path: &Path) -> String {
    let mut out = String::new();
    for byte in path.to_str().unwrap().bytes() {
        match byte {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(byte as char)
            }
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

#[test]
fn a_dot_is_the_current_folder() {
    let root = tempfile::tempdir().unwrap();
    let here = dunce::canonicalize(root.path()).unwrap();
    let args = ["run", "Develop_Feature", "--folder", "."];
    assert_eq!(
        ask_in(&args, LINK_LIMIT, root.path(), &mut no_input),
        opens(&format!(
            "synapse://run/Develop_Feature?folder={}",
            encoded_path(&here)
        ))
    );
}

#[test]
fn the_input_is_written_without_spaces_and_in_its_order() {
    assert_eq!(
        ask_with_input("{ \"z\": 1,\n  \"a\": \"b c\" }\n", LINK_LIMIT),
        opens("synapse://run/Develop_Feature?input=%7B%22z%22%3A1%2C%22a%22%3A%22b%20c%22%7D")
    );
}

#[test]
fn a_run_can_be_asked_for_without_a_terminal() {
    assert_eq!(
        ask(&["run", "A", "--without-terminal"]),
        opens("synapse://run/A?terminal=no")
    );
    for kind in ["note", "execution", "pipeline"] {
        refuses(
            &[kind, "A", "--without-terminal"],
            "--without-terminal is only for run",
        );
    }
}

#[test]
fn wrong_options_of_a_run_are_refused_with_code_2() {
    refuses(&["run"], "say which pipeline to open");
    refuses(
        &["run", "A", "--harness", "x"],
        "unknown option '--harness'",
    );
    for option in ["--input", "--name", "--folder"] {
        refuses(&["run", "A", option], &format!("{option} needs a value"));
        refuses(
            &["run", "A", option, ""],
            &format!("{option} needs a value"),
        );
        refuses(
            &["run", "A", option, "--print"],
            &format!("{option} needs a value"),
        );
        refuses(
            &["run", "A", option, "x", option, "y"],
            &format!("{option} is given twice"),
        );
        for kind in ["note", "execution", "pipeline"] {
            refuses(
                &[kind, "A", option, "x"],
                &format!("{option} is only for run"),
            );
        }
    }
}

#[test]
fn a_name_the_app_would_not_take_is_refused_before_the_input_is_read() {
    let name = |name: &str, message: &str| {
        refuses(&["run", "A", "--input", "-", "--name", name], message);
    };
    name("  ", "the name is blank");
    name("a\nb", "the name has a control character");
    name(&"a".repeat(121), "the name is longer than 120 characters");
    // The app counts this character as two.
    name(
        &"\u{1F600}".repeat(61),
        "the name is longer than 120 characters",
    );
    assert!(ask(&["run", "A", "--name", &"\u{1F600}".repeat(60)]).is_ok());
}

#[track_caller]
fn fails(asked: Result<Asked, Refused>, message: &str) {
    let refused = asked.unwrap_err();
    assert_eq!(refused.code, 1, "{refused:?}");
    assert!(refused.message.starts_with(message), "{refused:?}");
}

#[test]
fn an_input_that_cannot_be_used_is_refused_with_code_1() {
    let args = ["run", "A", "--input", "gone.json"];
    let mut gone = |_: &str| Err(io::Error::from(io::ErrorKind::NotFound));
    fails(
        ask_in(&args, LINK_LIMIT, Path::new("/"), &mut gone),
        "--input gone.json cannot be read: ",
    );
    fails(ask_with_input("{", LINK_LIMIT), "--input - is not JSON: ");
    fails(ask_with_input("", LINK_LIMIT), "--input - is not JSON: ");
}

#[test]
fn a_folder_that_is_not_there_is_refused_with_code_1() {
    let root = tempfile::tempdir().unwrap();
    std::fs::write(root.path().join("file"), "").unwrap();
    let ask = |folder| {
        let args = ["run", "A", "--folder", folder];
        ask_in(&args, LINK_LIMIT, root.path(), &mut no_input)
    };
    fails(ask("gone"), "the folder gone cannot be opened: ");
    fails(ask("file"), "file is not a folder");
}

#[test]
fn an_input_past_the_limit_says_what_else_to_do() {
    let link = "synapse://run/Develop_Feature?input=%22abc%22";
    assert_eq!(ask_with_input("\"abc\"", link.len()), opens(link));
    assert_eq!(
        ask_with_input("\"abc\"", link.len() - 1),
        Err(Refused {
            code: 1,
            message: "the link is 45 characters long, and this system opens at most 44; give the \
                      input a shorter text, or start the run with synapse-pipeline run"
                .into()
        })
    );
}

#[test]
fn the_link_is_the_last_argument_of_the_systems_opener() {
    let link = "synapse://note/synapse-001";
    let command = opener(link);
    let args: Vec<_> = command.get_args().collect();
    if cfg!(target_os = "macos") {
        assert_eq!(command.get_program(), "/usr/bin/open");
        assert_eq!(args, [link]);
    } else if cfg!(windows) {
        assert_eq!(command.get_program(), "rundll32.exe");
        assert_eq!(args, ["url.dll,FileProtocolHandler", link]);
    } else {
        assert_eq!(command.get_program(), "xdg-open");
        assert_eq!(args, [link]);
    }
}

#[cfg(unix)]
mod running {
    use std::process::Command;
    use std::time::{Duration, Instant};
    use synapse_desktop_host::open_command::{run_opener, OPEN_WAIT};

    fn shell(script: &str) -> Command {
        let mut command = Command::new("sh");
        command.args(["-c", script]);
        command
    }

    #[test]
    fn an_opener_that_works_is_no_error() {
        assert_eq!(run_opener(shell("exit 0"), OPEN_WAIT), Ok(()));
    }

    #[test]
    fn an_opener_that_fails_gives_its_error() {
        let why = run_opener(shell("echo no app for it >&2; exit 3"), OPEN_WAIT).unwrap_err();
        assert!(why.starts_with("sh failed (exit status: 3)"), "{why}");
        assert!(why.ends_with(": no app for it"), "{why}");
    }

    #[test]
    fn an_opener_that_is_missing_is_an_error() {
        let why = run_opener(Command::new("/no/such/opener"), OPEN_WAIT).unwrap_err();
        assert!(
            why.starts_with("/no/such/opener could not be run: "),
            "{why}"
        );
    }

    #[test]
    fn an_opener_that_lasts_is_not_waited_for() {
        let started = Instant::now();
        assert_eq!(
            run_opener(shell("sleep 5"), Duration::from_millis(50)),
            Ok(())
        );
        assert!(started.elapsed() < Duration::from_secs(4));
    }
}

#[test]
fn a_view_a_report_and_a_schema_have_their_links() {
    assert_eq!(
        ask(&["view", "Ready_Without_Task"]),
        opens("synapse://view/Ready_Without_Task")
    );
    assert_eq!(
        ask(&["report", "Vault_Health", "--print"]),
        prints("synapse://report/Vault_Health")
    );
    // The `/` of a schema id is encoded; the app decodes the value.
    assert_eq!(
        ask(&["schema", "vault-task-note/v1"]),
        opens("synapse://schema/vault-task-note%2Fv1")
    );
}

#[test]
fn a_note_with_a_heading_has_it_after_a_hash() {
    assert_eq!(
        ask(&["note", "synapse-176#Approach::Alternatives considered"]),
        opens("synapse://note/synapse-176#Approach%3A%3AAlternatives%20considered")
    );
    // A `#` with nothing on one side is part of the value.
    assert_eq!(ask(&["note", "a#"]), opens("synapse://note/a%23"));
}

/// A host that answers one request with `status` and gives back what it was sent.
fn one_answer(status: &'static str) -> (String, std::thread::JoinHandle<String>) {
    use std::io::{Read, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let address = format!("http://{}/links", listener.local_addr().unwrap());
    let handle = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let mut request = Vec::new();
        let mut buffer = [0u8; 1024];
        // The request ends with the link, which the test sends.
        while !String::from_utf8_lossy(&request).ends_with("synapse://note/a") {
            let read = stream.read(&mut buffer).unwrap();
            if read == 0 {
                break;
            }
            request.extend_from_slice(&buffer[..read]);
        }
        let body = if status == "200" {
            r#"{"shown":true}"#
        } else {
            r#"{"shown":false}"#
        };
        let response = format!(
            "HTTP/1.1 {status} X\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
            body.len()
        );
        stream.write_all(response.as_bytes()).unwrap();
        String::from_utf8(request).unwrap()
    });
    (address, handle)
}

#[test]
fn a_link_is_sent_to_the_host_with_its_token() {
    let (address, host) = one_answer("200");
    let sent = send_to_host("synapse://note/a", &address, "tok", HOST_WAIT);
    assert_eq!(sent, Ok(true));
    let request = host.join().unwrap();
    assert!(request.starts_with("POST /links HTTP/1.1\r\n"), "{request}");
    assert!(
        request.contains("authorization: Bearer tok\r\n"),
        "{request}"
    );
    assert!(request.ends_with("\r\n\r\nsynapse://note/a"), "{request}");
}

#[test]
fn the_host_says_when_no_page_took_the_link_and_a_missing_host_is_an_error() {
    let (address, host) = one_answer("409");
    assert_eq!(
        send_to_host("synapse://note/a", &address, "tok", HOST_WAIT),
        Ok(false)
    );
    host.join().unwrap();
    // A port nothing listens on: bound and dropped.
    let free = std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap();
    let missing = format!("http://{free}/links");
    assert!(send_to_host("synapse://note/a", &missing, "tok", HOST_WAIT).is_err());
    assert!(send_to_host("synapse://note/a", "ftp://x/links", "tok", HOST_WAIT).is_err());
}
