//! The app's own settings, kept in one JSON file.

use crate::dispatch::HostError;
use crate::efforts::is_effort_for;
use crate::environment::{expand_home, Environment};
use crate::messages::{AppConfig, AppConfigPatch, Harness, HomeCard, HomeLayout, HomeView};
use regex::Regex;
use serde::Deserialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

/// `$XDG_CONFIG_HOME/synapse-desktop/config.json`, or `~/.config/synapse-desktop/config.json`.
pub fn config_file(environment: &Environment) -> PathBuf {
    environment
        .config_base()
        .join("synapse-desktop")
        .join("config.json")
}

fn default_config() -> AppConfig {
    AppConfig {
        work_dir: None,
        definition_paths: vec![],
        default_harness: None,
        default_models: BTreeMap::new(),
        default_efforts: BTreeMap::new(),
        env: BTreeMap::new(),
        recent_vaults: vec![],
        terminal_folder: None,
        graph_repos: BTreeMap::new(),
        home_cards: vec![],
        home_layout: default_home_layout(),
        home_refresh_hours: DEFAULT_REFRESH_HOURS,
        app_font: None,
        terminal_font: None,
        app_font_size: DEFAULT_APP_FONT_SIZE,
        terminal_font_size: DEFAULT_TERMINAL_FONT_SIZE,
        font_scale: DEFAULT_FONT_SCALE,
        notify_when_waiting: true,
    }
}

/// The ids of the Home cards the app draws itself, in the order of the Node host.
const BUILT_IN_HOME_CARDS: [&str; 5] = [
    "needs-attention",
    "continue",
    "vault",
    "pipelines",
    "code-graph",
];

/// The layout of a config without one: the Home page as it was before cards could be arranged.
fn default_home_layout() -> HomeLayout {
    HomeLayout {
        left: vec!["needs-attention".into(), "continue".into()],
        right: vec!["vault".into(), "pipelines".into(), "code-graph".into()],
    }
}

/// How often the Home cards are refreshed when nothing says another.
const DEFAULT_REFRESH_HOURS: u32 = 2;

fn default_refresh_hours() -> u32 {
    DEFAULT_REFRESH_HOURS
}

const DEFAULT_APP_FONT_SIZE: u32 = 18;
const DEFAULT_TERMINAL_FONT_SIZE: u32 = 15;
const DEFAULT_FONT_SCALE: u32 = 100;

fn default_app_font_size() -> u32 {
    DEFAULT_APP_FONT_SIZE
}

fn default_terminal_font_size() -> u32 {
    DEFAULT_TERMINAL_FONT_SIZE
}

fn default_font_scale() -> u32 {
    DEFAULT_FONT_SCALE
}

fn default_notify_when_waiting() -> bool {
    true
}

/// The file as it is read: one written before a setting existed has its default.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Stored {
    work_dir: Option<String>,
    definition_paths: Vec<String>,
    default_harness: Option<Harness>,
    #[serde(default)]
    default_models: BTreeMap<Harness, String>,
    #[serde(default)]
    default_efforts: BTreeMap<Harness, String>,
    #[serde(default)]
    env: BTreeMap<String, String>,
    #[serde(default)]
    recent_vaults: Vec<String>,
    #[serde(default)]
    terminal_folder: Option<String>,
    #[serde(default)]
    graph_repos: BTreeMap<String, String>,
    #[serde(default)]
    home_cards: Vec<HomeCard>,
    #[serde(default = "default_home_layout")]
    home_layout: HomeLayout,
    #[serde(default = "default_refresh_hours")]
    home_refresh_hours: u32,
    #[serde(default)]
    app_font: Option<String>,
    #[serde(default)]
    terminal_font: Option<String>,
    #[serde(default = "default_app_font_size")]
    app_font_size: u32,
    #[serde(default = "default_terminal_font_size")]
    terminal_font_size: u32,
    #[serde(default = "default_font_scale")]
    font_scale: u32,
    #[serde(default = "default_notify_when_waiting")]
    notify_when_waiting: bool,
}

/// What the file says. A missing file is the default configuration; a file that does not parse is an
/// error.
pub fn load_stored(file: &Path) -> Result<AppConfig, HostError> {
    let text = match std::fs::read_to_string(file) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(default_config()),
        Err(error) => return Err(HostError::internal(error.to_string())),
    };
    let stored: Stored =
        serde_json::from_str(&text).map_err(|e| HostError::internal(e.to_string()))?;
    Ok(AppConfig {
        work_dir: stored.work_dir,
        definition_paths: stored.definition_paths,
        default_harness: stored.default_harness,
        default_models: stored.default_models,
        default_efforts: stored.default_efforts,
        env: stored.env,
        recent_vaults: stored.recent_vaults,
        terminal_folder: stored.terminal_folder,
        graph_repos: stored.graph_repos,
        home_cards: stored.home_cards,
        home_layout: stored.home_layout,
        home_refresh_hours: stored.home_refresh_hours,
        app_font: stored.app_font,
        terminal_font: stored.terminal_font,
        app_font_size: stored.app_font_size,
        terminal_font_size: stored.terminal_font_size,
        font_scale: stored.font_scale,
        notify_when_waiting: stored.notify_when_waiting,
    })
}

/// Where Synapse keeps its working files when nothing names a place: the same `.cache/synapse/work`
/// in the home folder that `synapse` and `synapse-pipeline` use.
pub fn default_work_dir(environment: &Environment) -> Option<String> {
    if environment.home.as_os_str().is_empty() {
        return None;
    }
    Some(
        environment
            .home
            .join(".cache")
            .join("synapse")
            .join("work")
            .to_string_lossy()
            .to_string(),
    )
}

/// The settings that hold a folder, with `~` in them expanded.
pub fn expand_config_paths(config: AppConfig, home: &Path) -> AppConfig {
    AppConfig {
        work_dir: config.work_dir.map(|p| expand_home(&p, home)),
        definition_paths: config
            .definition_paths
            .iter()
            .map(|p| expand_home(p, home))
            .collect(),
        terminal_folder: config.terminal_folder.map(|p| expand_home(&p, home)),
        graph_repos: config
            .graph_repos
            .into_iter()
            .map(|(key, path)| (key, expand_home(&path, home)))
            .collect(),
        ..config
    }
}

/// The configuration in force. The work directory is `SYNAPSE_WORK_DIR` when the app sets it for its
/// programs or the host was started with it, else the one saved, else the default.
pub fn load_config(file: &Path, environment: &Environment) -> Result<AppConfig, HostError> {
    let mut config = expand_config_paths(load_stored(file)?, &environment.home);
    let named = config
        .env
        .get("SYNAPSE_WORK_DIR")
        .filter(|v| !v.is_empty())
        .cloned()
        .or_else(|| environment.var("SYNAPSE_WORK_DIR").map(String::from));
    config.work_dir = named
        .or_else(|| config.work_dir.clone().filter(|v| !v.is_empty()))
        .or_else(|| default_work_dir(environment));
    Ok(config)
}

/// Written beside the file and renamed over it, so a reader never sees half of it.
pub fn save_config(file: &Path, config: &AppConfig) -> Result<(), HostError> {
    let internal = |e: std::io::Error| HostError::internal(e.to_string());
    if let Some(dir) = file.parent() {
        std::fs::create_dir_all(dir).map_err(internal)?;
    }
    let temporary = PathBuf::from(format!("{}.tmp", file.display()));
    let text =
        serde_json::to_string_pretty(config).map_err(|e| HostError::internal(e.to_string()))?;
    std::fs::write(&temporary, text + "\n").map_err(internal)?;
    std::fs::rename(&temporary, file).map_err(internal)
}

fn matches(cell: &'static OnceLock<Regex>, pattern: &str, text: &str) -> bool {
    cell.get_or_init(|| Regex::new(pattern).unwrap())
        .is_match(text)
}

/// A variable's name: the form every shell takes.
pub fn is_env_name(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    name.len() <= 128 && matches(&CELL, r"^[A-Za-z_][A-Za-z0-9_]*$", name)
}

/// A model as a harness is given it on its command line.
pub fn is_model_name(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    matches(&CELL, r"^[A-Za-z0-9][A-Za-z0-9._:/@+~\[\]-]{0,199}$", name)
}

/// `<repo>@<branch>`: a folder's name, with no separator and no dots alone.
pub fn is_namespace(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    matches(
        &CELL,
        r"^[A-Za-z0-9._+-]{1,128}@[A-Za-z0-9._+-]{1,128}$",
        name,
    )
}

/// A definition's name is its file's name: an identifier.
pub fn is_definition_name(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    name.len() <= 128 && matches(&CELL, r"^[A-Za-z][A-Za-z0-9_]*$", name)
}

/// A run's id names a directory, so it may not hold a separator or a dot.
pub fn is_execution_id(name: &str) -> bool {
    static CELL: OnceLock<Regex> = OnceLock::new();
    matches(&CELL, r"^[A-Za-z0-9_-]{1,64}$", name)
}

/// What is wrong with a configuration, or none: the rules of every setting.
pub fn problem_with(config: &AppConfig) -> Option<String> {
    let folder = |text: &str| !text.is_empty() && text.len() <= 4096;
    if config.work_dir.as_deref().is_some_and(str::is_empty) {
        return Some("workDir must not be empty".into());
    }
    if config.definition_paths.iter().any(String::is_empty) {
        return Some("a definition path must not be empty".into());
    }
    if let Some(bad) = config.default_models.values().find(|m| !is_model_name(m)) {
        return Some(format!("{bad} is not the name of a model"));
    }
    if let Some((harness, effort)) = config
        .default_efforts
        .iter()
        .find(|(h, e)| !is_effort_for(**h, e))
    {
        return Some(format!("{harness:?} does not offer effort '{effort}'"));
    }
    if let Some(bad) = config.env.keys().find(|k| !is_env_name(k)) {
        return Some(format!("{bad} is not the name of a variable"));
    }
    if config.env.values().any(|v| v.len() > 4096) {
        return Some("a variable's value is at most 4096 characters".into());
    }
    if config.env.len() > 64 {
        return Some("at most 64 variables".into());
    }
    if config.recent_vaults.len() > 8 || config.recent_vaults.iter().any(String::is_empty) {
        return Some("at most 8 vaults, each named".into());
    }
    if config
        .terminal_folder
        .as_deref()
        .is_some_and(|f| !folder(f))
    {
        return Some("terminalFolder is a path of 1 to 4096 characters".into());
    }
    if config.graph_repos.keys().any(|k| !is_namespace(k)) {
        return Some("a graph is named <repo>@<branch>".into());
    }
    if config.graph_repos.values().any(|p| !folder(p)) {
        return Some("a repository is a path of 1 to 4096 characters".into());
    }
    if config.graph_repos.len() > 64 {
        return Some("at most 64 repositories".into());
    }
    if config.home_cards.len() > 32 {
        return Some("at most 32 cards".into());
    }
    if let Some(problem) = config.home_cards.iter().find_map(problem_with_card) {
        return Some(problem.into());
    }
    if let Some(problem) = problem_with_layout(&config.home_layout) {
        return Some(problem.into());
    }
    if !(1..=168).contains(&config.home_refresh_hours) {
        return Some("homeRefreshHours is a whole number from 1 to 168".into());
    }
    if [&config.app_font, &config.terminal_font]
        .into_iter()
        .flatten()
        .any(|font| !is_font(font))
    {
        return Some(
            "a font is a CSS font list of 1 to 200 characters, without ; { } < > ( ) or a backslash"
                .into(),
        );
    }
    if !(10..=32).contains(&config.app_font_size) {
        return Some("appFontSize is a whole number from 10 to 32".into());
    }
    if !(8..=40).contains(&config.terminal_font_size) {
        return Some("terminalFontSize is a whole number from 8 to 40".into());
    }
    if !(50..=300).contains(&config.font_scale) {
        return Some("fontScale is a whole number from 50 to 300".into());
    }
    None
}

/// A font list is written into a CSS property, so it holds font names and nothing that could end
/// the declaration or open a function.
fn is_font(font: &str) -> bool {
    (1..=200).contains(&font.encode_utf16().count())
        && !font
            .chars()
            .any(|c| c <= '\u{1f}' || c == '\u{7f}' || ";{}<>()\\".contains(c))
}

/// What is wrong with the Home layout, or none: the same rules and messages as the Node host. Ids
/// it does not know are accepted, so a layout written by a newer version still loads.
fn problem_with_layout(layout: &HomeLayout) -> Option<&'static str> {
    let ids: Vec<&String> = layout.left.iter().chain(&layout.right).collect();
    if ids.iter().any(|id| !is_execution_id(id)) {
        return Some("a card id is 1 to 64 letters, digits, - or _");
    }
    if ids.len() > 64 {
        return Some("homeLayout holds at most 64 cards");
    }
    let mut seen = std::collections::HashSet::new();
    if !ids.iter().all(|id| seen.insert(*id)) {
        return Some("a card shows once in homeLayout");
    }
    None
}

/// What is wrong with a Home card, or none: the same rules and messages as the Node host.
fn problem_with_card(card: &HomeCard) -> Option<&'static str> {
    if !is_execution_id(&card.id) {
        return Some("a card id is 1 to 64 letters, digits, - or _");
    }
    if BUILT_IN_HOME_CARDS.contains(&card.id.as_str()) {
        return Some("a pipeline card id must not be the id of a built-in card");
    }
    if card.pipeline.is_empty() {
        return Some("a card names its pipeline");
    }
    // UTF-16 code units, as zod's string length counts them on the Node host.
    if !(1..=200).contains(&card.title.encode_utf16().count()) {
        return Some("a card title is 1 to 200 characters");
    }
    let fields: Vec<&str> = match &card.view {
        HomeView::List {
            items,
            title,
            subtitle,
            link,
            badge,
            tone,
            link2,
            details,
            group,
            ..
        } => [
            Some(items),
            Some(title),
            subtitle.as_ref(),
            link.as_ref(),
            badge.as_ref(),
            tone.as_ref(),
            link2.as_ref(),
            details.as_ref(),
            group.as_ref(),
        ]
        .into_iter()
        .flatten()
        .map(String::as_str)
        .collect(),
        HomeView::Tiles { tiles } => tiles
            .iter()
            .flat_map(|t| [Some(&t.field), t.tone.as_ref()])
            .flatten()
            .map(String::as_str)
            .collect(),
        HomeView::Text => vec![],
    };
    if fields.iter().any(|f| f.is_empty()) {
        return Some("a field name must not be empty");
    }
    if let HomeView::List {
        link2,
        link2_label,
        details,
        details_label,
        ..
    } = &card.view
    {
        // A label without its field is accepted and ignored.
        let labelled = [
            (
                link2,
                link2_label,
                "a second link needs a label of 1 to 40 characters",
            ),
            (
                details,
                details_label,
                "details needs a label of 1 to 40 characters",
            ),
        ];
        for (field, label, problem) in labelled {
            let label_length = label.as_ref().map_or(0, |l| l.encode_utf16().count());
            if field.is_some() && !(1..=40).contains(&label_length) {
                return Some(problem);
            }
        }
    }
    None
}

/// The saved settings with `patch` over them, checked, with `~` expanded.
pub fn merged(
    stored: AppConfig,
    patch: AppConfigPatch,
    home: &Path,
) -> Result<AppConfig, HostError> {
    let config = AppConfig {
        work_dir: patch.work_dir.unwrap_or(stored.work_dir),
        definition_paths: patch.definition_paths.unwrap_or(stored.definition_paths),
        default_harness: patch.default_harness.unwrap_or(stored.default_harness),
        default_models: patch.default_models.unwrap_or(stored.default_models),
        default_efforts: patch.default_efforts.unwrap_or(stored.default_efforts),
        env: patch.env.unwrap_or(stored.env),
        recent_vaults: patch.recent_vaults.unwrap_or(stored.recent_vaults),
        terminal_folder: patch.terminal_folder.unwrap_or(stored.terminal_folder),
        graph_repos: patch.graph_repos.unwrap_or(stored.graph_repos),
        home_cards: patch.home_cards.unwrap_or(stored.home_cards),
        home_layout: patch.home_layout.unwrap_or(stored.home_layout),
        home_refresh_hours: patch
            .home_refresh_hours
            .unwrap_or(stored.home_refresh_hours),
        app_font: patch.app_font.unwrap_or(stored.app_font),
        terminal_font: patch.terminal_font.unwrap_or(stored.terminal_font),
        app_font_size: patch.app_font_size.unwrap_or(stored.app_font_size),
        terminal_font_size: patch
            .terminal_font_size
            .unwrap_or(stored.terminal_font_size),
        font_scale: patch.font_scale.unwrap_or(stored.font_scale),
        notify_when_waiting: patch
            .notify_when_waiting
            .unwrap_or(stored.notify_when_waiting),
    };
    if let Some(problem) = problem_with(&config) {
        return Err(HostError::bad_request(format!(
            "invalid parameters: {problem}"
        )));
    }
    Ok(expand_config_paths(config, home))
}
