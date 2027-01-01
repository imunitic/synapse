//! OpenCode with no terminal: the session that answers, the one that writes or reads the vault,
//! and the text among the events they print.

use crate::agents::{Access, AgentRun, Command};
use crate::harness::note_access::{HELPERS, TAG_FILES};
use crate::harness::parts::{strings, HarnessLaunch, NoteAsk};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub const LAUNCH: HarnessLaunch = HarnessLaunch {
    allows_only_listed_commands: true,
    writes_from_files: false,
    effort_needs_model: Some("an OpenCode variant needs a model"),
    answer_command,
    note_command,
    final_text,
};

/// OpenCode's `-m M#E`. It takes the variant only as part of a model, so an effort without one
/// adds nothing; the caller refuses that case before it gets here.
pub fn model_args(model: Option<&str>, effort: Option<&str>) -> Vec<String> {
    model
        .map(|m| match effort {
            Some(e) => format!("{m}#{e}"),
            None => m.to_string(),
        })
        .into_iter()
        .flat_map(|v| ["-m".to_string(), v])
        .collect()
}

/// The same for OpenCode: a command is allowed by its start, and all else is denied.
pub fn opencode_permission() -> serde_json::Value {
    let mut bash = serde_json::Map::new();
    bash.insert("*".into(), json!("deny"));
    bash.insert("synapse *".into(), json!("allow"));
    for command in HELPERS {
        bash.insert(format!("{command} *"), json!("allow"));
    }
    let mut edit = serde_json::Map::new();
    edit.insert("*".into(), json!("deny"));
    for file in TAG_FILES {
        edit.insert(file.into(), json!("allow"));
    }
    json!({ "bash": bash, "edit": edit, "webfetch": "deny" })
}

/// The same for OpenCode: those commands, and every other command and every edit denied.
pub fn opencode_read_permission() -> serde_json::Value {
    json!({
        "bash": {
            "*": "deny",
            "synapse vault-search-text *": "allow",
            "synapse vault-list*": "allow",
            "synapse vault-read *": "allow",
        },
        "edit": { "*": "deny" },
        "webfetch": "deny",
    })
}

fn permissions(permission: Value) -> BTreeMap<String, String> {
    BTreeMap::from([(
        "OPENCODE_CONFIG_CONTENT".to_string(),
        json!({ "permission": permission }).to_string(),
    )])
}

/// OpenCode has no flag for added instructions, so they go in front of the prompt.
fn answer_command(run: &AgentRun) -> Command {
    Command {
        program: "opencode".into(),
        args: [
            strings(&["run", "--standalone"]),
            if run.on_line.is_some() {
                strings(&["--format", "json"])
            } else {
                Vec::new()
            },
            strings(&["--auto", "--archived"]),
            model_args(run.model.as_deref(), run.effort.as_deref()),
            vec![format!("{}\n\n{}", run.system, run.prompt)],
        ]
        .concat(),
        env: permissions(json!({
            "edit": "deny", "bash": "deny", "webfetch": "deny", "external_directory": "deny",
        })),
        stdin: String::new(),
    }
}

fn note_command(ask: &NoteAsk) -> Command {
    Command {
        program: ask.plan.command.clone(),
        args: [
            strings(&["run", "--standalone"]),
            if ask.stream {
                strings(&["--format", "json"])
            } else {
                Vec::new()
            },
            strings(&["--auto", "--archived"]),
            ask.plan.args.clone(),
            model_args(ask.model, ask.effort),
            vec![ask.prompt.to_string()],
        ]
        .concat(),
        env: permissions(if ask.access == Access::Read {
            opencode_read_permission()
        } else {
            opencode_permission()
        }),
        stdin: String::new(),
    }
}

/// The `text` parts of the last message, joined.
fn final_text(events: &[Value]) -> String {
    let mut message = Value::Null;
    let mut answer = String::new();
    for event in events.iter().filter(|e| e["type"] == "text") {
        if event["part"]["messageID"] != message {
            message = event["part"]["messageID"].clone();
            answer.clear();
        }
        answer.push_str(event["part"]["text"].as_str().unwrap_or(""));
    }
    answer
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn opencode_is_given_the_variant_as_part_of_the_model() {
        assert_eq!(
            model_args(Some("prov/model"), Some("high")),
            ["-m", "prov/model#high"]
        );
        assert!(model_args(None, Some("high")).is_empty());
        assert!(model_args(None, None).is_empty());
    }
}
