//! The models Claude Code can be asked to use: it names its aliases when it is asked, in a session
//! that does not call a model, what its `/model` command takes.

use crate::config::is_model_name;
use crate::harness::parts::Pending;
use crate::messages::{ModelCatalog, ModelOption};
use crate::models::{colour, nothing, ProgramRunner};
use regex::Regex;
use std::collections::BTreeMap;

/// The aliases Claude Code takes, from the answer of its `/model` command: `Current model: X` and
/// `Usage: /model <name>. Available: a, b, c, or a full model ID.`
pub fn parse_claude_models(stdout: &str) -> (Option<String>, Vec<String>) {
    let text = colour().replace_all(stdout, "").to_string();
    let current = Regex::new(r"(?m)Current model:\s*`?([^`\n]+?)`?\s*$")
        .unwrap()
        .captures(&text)
        .map(|c| c[1].to_string());
    let list = Regex::new(r"(?m)Available:\s*(.+?)(?:,?\s*or a full model ID)?\.?\s*$")
        .unwrap()
        .captures(&text)
        .map(|c| c[1].to_string());
    let mut names: Vec<String> = Vec::new();
    for name in list.as_deref().unwrap_or("").split(',') {
        let name = name.trim();
        if is_model_name(name) && !names.iter().any(|n| n == name) {
            names.push(name.to_string());
        }
    }
    (current, names)
}

/// The catalogue of Claude Code, from what `/model` answered.
pub fn claude_catalog(stdout: &str) -> ModelCatalog {
    let (current, names) = parse_claude_models(stdout);
    let note = if names.is_empty() {
        None
    } else {
        Some(format!(
            "{}Any full model ID can be typed as well.",
            current
                .map(|c| format!("It is on {c} now. "))
                .unwrap_or_default()
        ))
    };
    ModelCatalog {
        models: names
            .into_iter()
            .map(|id| ModelOption {
                id,
                provider: None,
                available: true,
                detail: None,
            })
            .collect(),
        read_at: None,
        note,
    }
}

/// Claude Code's models, read by running it with `env`.
pub fn models(runner: ProgramRunner, env: BTreeMap<String, String>) -> Pending<ModelCatalog> {
    Box::pin(async move {
        // A command of the session that is answered here, without a call to a model, and kept out
        // of the sessions the person has.
        let answer = runner
            .run(
                "claude",
                &["-p", "/model", "--no-session-persistence"],
                &env,
            )
            .await;
        if answer.code == 0 {
            claude_catalog(&answer.stdout)
        } else {
            nothing()
        }
    })
}
