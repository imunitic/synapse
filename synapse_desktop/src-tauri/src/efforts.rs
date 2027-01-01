//! The efforts each harness offers and the harness, model and effort an agent run of the app uses.
//! The same values and rules as the Node host's `shared/efforts.ts` and `choiceOf` in
//! `server/calls.ts`.

use crate::dispatch::HostError;
use crate::harness::harness_run;
use crate::messages::{AppConfig, Harness};
use regex::Regex;
use std::sync::OnceLock;

/// Claude's `--effort` values.
pub const CLAUDE_EFFORTS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];
/// Codex's `model_reasoning_effort` values: the names its `ReasoningEffort` enum knows.
pub const CODEX_EFFORTS: [&str; 9] = [
    "none",
    "minimal",
    "low",
    "medium",
    "high",
    "xhigh",
    "max",
    "ultra",
    "persistent",
];

/// An OpenCode variant: named by the model, so any name of this shape. It starts with a letter or a
/// digit, so that it cannot be taken for a flag, and holds no `#`, which separates it from the model.
/// Every effort of the lists has this shape too.
pub fn is_variant_name(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    CELL.get_or_init(|| Regex::new(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$").unwrap())
        .is_match(name)
}

/// The efforts a harness offers, in order; none for OpenCode, whose variant is typed.
pub fn efforts_of(harness: Harness) -> Option<&'static [&'static str]> {
    match harness {
        Harness::Claude => Some(&CLAUDE_EFFORTS),
        Harness::Codex => Some(&CODEX_EFFORTS),
        Harness::Opencode => None,
    }
}

/// Whether the harness takes this effort.
pub fn is_effort_for(harness: Harness, effort: &str) -> bool {
    match efforts_of(harness) {
        Some(efforts) => efforts.contains(&effort),
        None => is_variant_name(effort),
    }
}

/// The harness, model and effort an agent run of the app uses.
#[derive(Clone, Debug, PartialEq)]
pub struct RunChoice {
    pub harness: Harness,
    pub model: Option<String>,
    pub effort: Option<String>,
}

/// The harness, model and effort of a request: what it names, else the defaults of the config. An
/// effort the harness does not offer is refused. Where an effort needs a model, without one a
/// request's own effort is refused and a default one is dropped.
pub fn choice_of(
    harness: Option<Harness>,
    model: Option<&String>,
    effort: Option<&String>,
    config: &AppConfig,
) -> Result<RunChoice, HostError> {
    let harness = harness
        .or(config.default_harness)
        .unwrap_or(Harness::Claude);
    let model = model
        .cloned()
        .or_else(|| config.default_models.get(&harness).cloned());
    let mut chosen = effort
        .cloned()
        .or_else(|| config.default_efforts.get(&harness).cloned());
    if let Some(value) = &chosen {
        if !is_effort_for(harness, value) {
            return Err(HostError::bad_request(format!(
                "{harness:?} does not offer effort '{value}'"
            )));
        }
    }
    if let Some(why) = harness_run(harness).launch.effort_needs_model {
        if model.is_none() && chosen.is_some() {
            if effort.is_some() {
                return Err(HostError::bad_request(why));
            }
            chosen = None;
        }
    }
    Ok(RunChoice {
        harness,
        model,
        effort: chosen,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn claude_offers_its_five_efforts() {
        for effort in CLAUDE_EFFORTS {
            assert!(is_effort_for(Harness::Claude, effort));
        }
        assert!(!is_effort_for(Harness::Claude, "minimal"));
    }

    #[test]
    fn codex_offers_minimal_and_max_but_not_an_unknown_name() {
        assert!(is_effort_for(Harness::Codex, "minimal"));
        assert!(is_effort_for(Harness::Codex, "max"));
        assert!(!is_effort_for(Harness::Codex, "extreme"));
    }

    #[test]
    fn opencode_takes_any_variant_name_but_not_a_leading_dash_or_a_hash() {
        assert!(is_effort_for(Harness::Opencode, "thinking-max.2"));
        for bad in ["", "-high", "a#b"] {
            assert!(!is_effort_for(Harness::Opencode, bad), "{bad:?}");
        }
    }
}
