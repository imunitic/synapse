//! The models Codex can be asked to use: it renders its own catalogue as JSON.

use crate::config::is_model_name;
use crate::harness::parts::Pending;
use crate::messages::{ModelCatalog, ModelOption};
use crate::models::{nothing, ProgramRunner};
use serde::Deserialize;
use std::collections::BTreeMap;

#[derive(Deserialize)]
struct CodexModel {
    slug: String,
    display_name: Option<String>,
    description: Option<String>,
    visibility: Option<String>,
    priority: Option<f64>,
}

#[derive(Deserialize)]
struct CodexCatalog {
    models: Vec<CodexModel>,
}

/// The models Codex lists, from its own catalogue as `codex debug models` renders it: the ones it
/// shows in its `/model`, in the order it gives them. The ones it keeps out of that list can still be
/// typed.
pub fn codex_catalog(stdout: &str) -> ModelCatalog {
    let Ok(parsed) = serde_json::from_str::<CodexCatalog>(stdout) else {
        return nothing();
    };
    let mut shown: Vec<CodexModel> = parsed
        .models
        .into_iter()
        .filter(|m| m.visibility.as_deref() == Some("list") && is_model_name(&m.slug))
        .collect();
    shown.sort_by(|a, b| {
        a.priority
            .unwrap_or(1e9)
            .partial_cmp(&b.priority.unwrap_or(1e9))
            .unwrap()
    });
    let note = (!shown.is_empty()).then(|| "Any model name can be typed as well.".to_string());
    ModelCatalog {
        models: shown
            .into_iter()
            .map(|m| {
                let detail = [m.display_name, m.description]
                    .into_iter()
                    .flatten()
                    .filter(|t| !t.is_empty())
                    .collect::<Vec<_>>()
                    .join(": ");
                ModelOption {
                    id: m.slug,
                    provider: None,
                    available: true,
                    detail: (!detail.is_empty()).then_some(detail),
                }
            })
            .collect(),
        note,
        read_at: None,
    }
}

/// Codex's models, read by running it with `env`.
pub fn models(runner: ProgramRunner, env: BTreeMap<String, String>) -> Pending<ModelCatalog> {
    Box::pin(async move {
        let answer = runner.run("codex", &["debug", "models"], &env).await;
        if answer.code == 0 {
            codex_catalog(&answer.stdout)
        } else {
            nothing()
        }
    })
}
