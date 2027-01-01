//! The models OpenCode can be asked to use: it prints its catalogue and the providers it is signed
//! in to.

use crate::harness::parts::Pending;
use crate::messages::{ModelCatalog, ModelOption};
use crate::models::{colour, nothing, ProgramRunner};
use regex::Regex;
use std::collections::{BTreeMap, BTreeSet};

/// The models in the output of `opencode models`: a line for each, `provider/model`.
pub fn parse_opencode_models(stdout: &str) -> Vec<(String, String)> {
    let mut found: Vec<(String, String)> = Vec::new();
    for raw in colour().replace_all(stdout, "").split('\n') {
        let id = raw.trim();
        let Some(slash) = id.find('/') else { continue };
        if slash < 1
            || slash == id.len() - 1
            || id.chars().any(char::is_whitespace)
            || found.iter().any(|(seen, _)| seen == id)
        {
            continue;
        }
        found.push((id.to_string(), id[..slash].to_string()));
    }
    found
}

/// The name a provider is listed by in `opencode models` from the name `opencode auth list` shows:
/// `OpenRouter` is `openrouter`.
fn slug(name: &str) -> String {
    name.to_lowercase()
        .chars()
        .filter(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        .collect()
}

/// The providers OpenCode has credentials for, from `opencode auth list`: a line for each, its name
/// first and then how it is connected, with lines around them that are not providers.
pub fn connected_providers(auth_list: &str) -> BTreeSet<String> {
    let row = Regex::new(r"^([A-Za-z][A-Za-z0-9 ._-]*?)\s{2,}\S").unwrap();
    colour()
        .replace_all(auth_list, "")
        .split('\n')
        .filter_map(|raw| row.captures(raw.trim()).map(|c| slug(&c[1])))
        .collect()
}

/// The provider that serves a model on OpenCode itself, which needs no credentials of the person's.
const OWN_PROVIDER: &str = "opencode";

/// The catalogue of OpenCode, from what it prints of its models and of the providers it is signed in
/// to.
pub fn opencode_catalog(models_output: &str, auth_output: &str) -> ModelCatalog {
    let connected = connected_providers(auth_output);
    let mut models: Vec<ModelOption> = parse_opencode_models(models_output)
        .into_iter()
        .map(|(id, provider)| ModelOption {
            available: provider == OWN_PROVIDER || connected.contains(&slug(&provider)),
            id,
            provider: Some(provider),
            detail: None,
        })
        .collect();
    // What can be used comes first, and then by name, by the code points of the names so that the
    // order is the same wherever it is read.
    models.sort_by(|a, b| b.available.cmp(&a.available).then_with(|| a.id.cmp(&b.id)));
    let usable = models.iter().filter(|m| m.available).count();
    let note = if models.is_empty() {
        Some("OpenCode listed no models.".to_string())
    } else if usable == models.len() {
        None
    } else {
        Some(format!(
            "{usable} of the {} models are of providers that are connected; the others need a login first.",
            models.len()
        ))
    };
    ModelCatalog {
        models,
        read_at: None,
        note,
    }
}

/// OpenCode's models, read by running it with `env`.
pub fn models(runner: ProgramRunner, env: BTreeMap<String, String>) -> Pending<ModelCatalog> {
    Box::pin(async move {
        let (models, auth) = tokio::join!(
            runner.run("opencode", &["models"], &env),
            runner.run("opencode", &["auth", "list"], &env)
        );
        if models.code == 0 {
            opencode_catalog(
                &models.stdout,
                if auth.code == 0 { &auth.stdout } else { "" },
            )
        } else {
            nothing()
        }
    })
}
