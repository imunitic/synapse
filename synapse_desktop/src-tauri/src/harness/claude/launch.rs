//! Claude Code with no terminal: the session that answers, the one that writes or reads the
//! vault, and the text among the events they print.

use crate::agents::{Access, AgentRun, Command};
use crate::harness::note_access::{HELPERS, LIST_FILES, TAG_FILES};
use crate::harness::parts::{strings, HarnessLaunch, NoteAsk};
use serde_json::Value;
use std::collections::BTreeMap;

pub const LAUNCH: HarnessLaunch = HarnessLaunch {
    allows_only_listed_commands: true,
    writes_from_files: true,
    effort_needs_model: None,
    answer_command,
    note_command,
    final_text,
};

/// Claude's `--model M --effort E`; nothing for what is absent.
pub fn model_args(model: Option<&str>, effort: Option<&str>) -> Vec<String> {
    [("--model", model), ("--effort", effort)]
        .into_iter()
        .filter_map(|(flag, value)| value.map(|v| [flag.to_string(), v.to_string()]))
        .flatten()
        .collect()
}

/// What a Claude Code session may use: the skills, the Synapse program with the read-only commands,
/// reading the files the skills keep their lists in and adding to the tag vocabulary. A command that
/// chains one of these with anything else is refused whole, and anything else is refused, not asked.
pub fn note_tools() -> String {
    let mut tools: Vec<String> = vec!["Skill".into(), "Read".into()];
    tools.extend(LIST_FILES.iter().map(|f| format!("Read({f})")));
    tools.push("Bash(synapse *)".into());
    tools.extend(HELPERS.iter().map(|c| format!("Bash({c} *)")));
    tools.extend(TAG_FILES.iter().map(|f| format!("Edit({f})")));
    // The files of the session's own folder, which is empty and removed when the session ends.
    tools.push("Edit(./**)".into());
    tools.join(",")
}

/// The three vault commands that read and search.
const READ_COMMANDS: [&str; 4] = [
    "synapse vault-search-text *",
    "synapse vault-list",
    "synapse vault-list *",
    "synapse vault-read *",
];

/// What a Claude Code session that only reads may use: the three vault commands that read and search,
/// and nothing else, no skill, no file and no edit.
pub fn read_tools() -> String {
    READ_COMMANDS
        .iter()
        .map(|c| format!("Bash({c})"))
        .collect::<Vec<_>>()
        .join(",")
}

fn answer_command(run: &AgentRun) -> Command {
    let streamed = run.on_line.is_some();
    Command {
        program: "claude".into(),
        args: [
            strings(&[
                "-p",
                "--output-format",
                if streamed { "stream-json" } else { "text" },
            ]),
            if streamed {
                strings(&["--verbose"])
            } else {
                Vec::new()
            },
            strings(&[
                "--no-session-persistence",
                "--permission-mode",
                "dontAsk",
                "--tools",
                "",
                "--append-system-prompt",
                &run.system,
            ]),
            model_args(run.model.as_deref(), run.effort.as_deref()),
        ]
        .concat(),
        env: BTreeMap::new(),
        stdin: run.prompt.clone(),
    }
}

fn note_command(ask: &NoteAsk) -> Command {
    // The folder of the Synapse package, when it is loaded for the session, is there to be read:
    // its skills and the schemas the vault holds notes to. A read session reads no file at all.
    let tools = match ask.plan.env.get("SYNAPSE_CONTENT_ROOT") {
        _ if ask.access == Access::Read => read_tools(),
        None => note_tools(),
        Some(root) => format!("{},Read({root}/**)", note_tools()),
    };
    Command {
        program: ask.plan.command.clone(),
        args: [
            strings(&["-p", "--output-format"]),
            // Streamed, every event is printed as a line, which needs --verbose.
            strings(if ask.stream {
                &["stream-json", "--verbose"]
            } else {
                &["text"]
            }),
            strings(&[
                "--no-session-persistence",
                "--permission-mode",
                "dontAsk",
                "--allowedTools",
            ]),
            vec![tools],
            ask.plan.args.clone(),
            model_args(ask.model, ask.effort),
        ]
        .concat(),
        env: BTreeMap::new(),
        stdin: ask.prompt.to_string(),
    }
}

/// The text of the last `result` event.
fn final_text(events: &[Value]) -> String {
    events
        .iter()
        .rev()
        .find(|e| e["type"] == "result")
        .and_then(|e| e["result"].as_str())
        .unwrap_or("")
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn claude_is_given_the_model_then_the_effort() {
        assert_eq!(
            model_args(Some("opus"), Some("high")),
            ["--model", "opus", "--effort", "high"]
        );
        assert_eq!(model_args(None, Some("high")), ["--effort", "high"]);
        assert!(model_args(None, None).is_empty());
    }
}
