//! `synapse-open`: opens a link of Synapse Desktop. `open_command` does the work.

use std::process::exit;
use synapse_desktop_host::open_command::{
    asked, opener, run_opener, send_to_host, Asked, Refused, HOST_WAIT, LINK_LIMIT, OPEN_WAIT,
    USAGE,
};

fn read_input(file: &str) -> std::io::Result<String> {
    if file == "-" {
        std::io::read_to_string(std::io::stdin())
    } else {
        std::fs::read_to_string(file)
    }
}

fn main() {
    let args: Result<Vec<String>, _> = std::env::args_os()
        .skip(1)
        .map(|arg| arg.into_string())
        .collect();
    let asked = match args {
        Ok(args) => {
            // Without a current folder only `--folder` fails, and it says so.
            let folder = std::env::current_dir().unwrap_or_default();
            asked(&args, LINK_LIMIT, &folder, &mut read_input)
        }
        Err(arg) => Err(Refused {
            code: 2,
            message: format!("{arg:?} is not Unicode text"),
        }),
    };
    match asked {
        Ok(Asked::Help) => print!("{USAGE}"),
        Ok(Asked::Print(link)) => println!("{link}"),
        Ok(Asked::Open(link)) => {
            // In a terminal of the app's host the page takes the link itself, without a reload; the
            // system's opener is used when that host is not there or no page of it took the link.
            if let (Ok(address), Ok(token)) = (
                std::env::var("SYNAPSE_DESKTOP_LINKS"),
                std::env::var("SYNAPSE_DESKTOP_LINKS_TOKEN"),
            ) {
                match send_to_host(&link, &address, &token, HOST_WAIT) {
                    Ok(true) => return,
                    Ok(false) => eprintln!(
                        "synapse-open: no page of the app is open; opening the link through the system"
                    ),
                    Err(why) => eprintln!(
                        "synapse-open: the app did not take the link ({why}); opening it through the system"
                    ),
                }
            }
            if let Err(why) = run_opener(opener(&link), OPEN_WAIT) {
                eprintln!("synapse-open: {why}");
                exit(1);
            }
        }
        Err(refused) => {
            eprintln!("synapse-open: {}", refused.message);
            if refused.code == 2 {
                eprint!("\n{USAGE}");
            }
            exit(refused.code);
        }
    }
}
