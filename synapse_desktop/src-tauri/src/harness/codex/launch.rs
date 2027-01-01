//! Codex with no terminal: the session that answers, the one that writes or reads the vault, and
//! the text among the events they print. It runs anything inside its sandbox.

use crate::agents::{Access, AgentRun, Command};
use crate::harness::parts::{strings, HarnessLaunch, NoteAsk};
use serde_json::Value;
use std::collections::BTreeMap;

pub const LAUNCH: HarnessLaunch = HarnessLaunch {
    allows_only_listed_commands: false,
    writes_from_files: false,
    effort_needs_model: None,
    answer_command,
    note_command,
    final_text,
};

/// Codex's `-m M -c model_reasoning_effort="E"`; nothing for what is absent.
pub fn model_args(model: Option<&str>, effort: Option<&str>) -> Vec<String> {
    let effort = effort.map(|e| format!("model_reasoning_effort=\"{e}\""));
    [("-m", model.map(String::from)), ("-c", effort)]
        .into_iter()
        .filter_map(|(flag, value)| value.map(|v| [flag.to_string(), v]))
        .flatten()
        .collect()
}

/// Codex has no flag for added instructions, so they go in front of the prompt.
fn answer_command(run: &AgentRun) -> Command {
    Command {
        program: "codex".into(),
        args: [
            strings(&["exec"]),
            if run.on_line.is_some() {
                strings(&["--json"])
            } else {
                Vec::new()
            },
            strings(&["--ephemeral", "--skip-git-repo-check", "-s", "read-only"]),
            model_args(run.model.as_deref(), run.effort.as_deref()),
        ]
        .concat(),
        env: BTreeMap::new(),
        stdin: format!("{}\n\n{}", run.system, run.prompt),
    }
}

/// The sandbox of a session that writes covers its working folder and the folders in `writable`,
/// where the vault and the skills' files are, and it has no network. A read session runs in the
/// read-only sandbox.
fn note_command(ask: &NoteAsk) -> Command {
    let reading = ask.access == Access::Read;
    Command {
        program: ask.plan.command.clone(),
        args: [
            strings(&["exec"]),
            if ask.stream {
                strings(&["--json"])
            } else {
                Vec::new()
            },
            strings(&[
                "--ephemeral",
                "--skip-git-repo-check",
                "-s",
                if reading {
                    "read-only"
                } else {
                    "workspace-write"
                },
                "-c",
                "approval_policy=\"never\"",
            ]),
            if reading {
                vec![]
            } else {
                ask.writable
                    .iter()
                    .flat_map(|d| ["--add-dir".to_string(), d.clone()])
                    .collect()
            },
            ask.plan.args.clone(),
            model_args(ask.model, ask.effort),
            strings(&["-"]),
        ]
        .concat(),
        env: BTreeMap::new(),
        stdin: ask.prompt.to_string(),
    }
}

/// The text of the last completed `agent_message` item.
fn final_text(events: &[Value]) -> String {
    events
        .iter()
        .rev()
        .find(|e| e["type"] == "item.completed" && e["item"]["type"] == "agent_message")
        .and_then(|e| e["item"]["text"].as_str())
        .unwrap_or("")
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codex_is_given_the_effort_as_a_config_value() {
        assert_eq!(
            model_args(Some("gpt-x"), Some("xhigh")),
            ["-m", "gpt-x", "-c", "model_reasoning_effort=\"xhigh\""]
        );
        assert_eq!(
            model_args(None, Some("xhigh")),
            ["-c", "model_reasoning_effort=\"xhigh\""]
        );
        assert!(model_args(None, None).is_empty());
    }
}
