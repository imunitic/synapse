//! The request a page can make of the host: its name, the parameters it takes and the result it
//! has. They are written by hand to match `shared/messages.ts`; the shared example files, which both
//! hosts read, are what keeps the two the same. A request with nothing to say answers `null`, which
//! is `()` here.

use crate::cli::is_schema_id;
use crate::config::{is_definition_name, is_execution_id, is_model_name};
use crate::efforts::is_variant_name;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

/// The rules of a request's parameters beyond their types: lengths, and the forms of names. A request
/// that breaks them is refused before its handler sees it, as the Node host refuses it.
pub trait Validate {
    /// The first rule the parameters break, in words.
    fn check(&self) -> Result<(), String> {
        Ok(())
    }
}

/// `field` is between `min` and `max` characters.
fn within(field: &str, text: &str, min: usize, max: usize) -> Result<(), String> {
    let length = text.chars().count();
    if length < min || length > max {
        return Err(format!("{field} is {min} to {max} characters"));
    }
    Ok(())
}

fn at_most(field: &str, text: &str, max: usize) -> Result<(), String> {
    within(field, text, 0, max)
}

fn named(field: &str, ok: bool, text: &str) -> Result<(), String> {
    if ok {
        Ok(())
    } else {
        Err(format!("{text:?} is not a valid {field}"))
    }
}

const DRAFT: usize = 200_000;

/// A coding agent the app works with.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Harness {
    Claude,
    Codex,
    Opencode,
}

/// A request with no parameters.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Nothing {}

// ---------------------------------------------------------------------------------------------
// Files, and the programs of Synapse
// ---------------------------------------------------------------------------------------------

/// One file or folder, by its path.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct PathParams {
    pub path: String,
}

/// The folder of a vault, as typed.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct VaultPathParams {
    pub path: String,
}

/// The folder whose last commit's tree is asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesSnapshotParams {
    pub folder: String,
}

/// A snapshot: the id of a tree object, null when the folder is not in a git repository, and where
/// HEAD was when it was taken (see `FolderChanges::head`).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct SnapshotAnswer {
    pub tree: Option<String>,
    pub head: Option<String>,
}

/// The folder whose position the bar under a terminal asks for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesPositionParams {
    pub folder: String,
}

/// Where a folder is, for the bar under a terminal: the repository it is in, where HEAD is (see
/// `FolderChanges::head`), and the lines that the working tree and the index add and remove against
/// HEAD. Outside a repository, the folder's own name, no root, no head and no counts.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct FolderPosition {
    pub repository: bool,
    /// The name of the repository's root folder, or of the folder itself outside a repository.
    pub name: String,
    pub root: Option<String>,
    pub head: Option<String>,
    pub added: u64,
    pub removed: u64,
}

/// The changes in a folder's working tree since a snapshot, or in one file of it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesDiffParams {
    pub folder: String,
    pub before: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
}

/// The commits of the branch a folder is on, `limit` at a time, after `before` when it is given; with
/// `query`, only those that match it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesLogParams {
    pub folder: String,
    pub limit: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub before: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub query: Option<String>,
}

/// What a commit changed, or one file of it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesCommitParams {
    pub folder: String,
    pub commit: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
}

/// One version of a file, which `path` names from the root of the repository: with `at`, a
/// commit or a tree, the one in it, and with `parent` too the one in its first parent; without `at`,
/// the file on disk. It is what is read, and what is opened outside the app.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesFileParams {
    pub folder: String,
    pub path: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub at: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<bool>,
}

/// One version of a file: its size, and its bytes as base64, which are null when it is over the limit.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangedFileBytes {
    pub size: u64,
    pub base64: Option<String>,
}

/// The folders whose code indexes are asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CodeStatesParams {
    pub folders: Vec<String>,
}

/// The folder whose repository's code index is brought up to date.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CodeRefreshParams {
    pub folder: String,
}

/// How an index stands.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum CodeIndexStatus {
    /// The folder is in no repository.
    None,
    /// The repository has no index.
    Missing,
    Current,
    Behind,
    /// The host is refreshing it.
    Running,
    /// The host's last refresh failed and there is no index.
    Failed,
}

/// How the code index of the repository a folder is in stands.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CodeIndexState {
    pub folder: String,
    pub state: CodeIndexStatus,
    /// The index that can be read, also while it is refreshed.
    pub namespace: Option<String>,
    /// When that index was built and of which commit: another text is another index.
    pub stamp: Option<String>,
    /// The repository's top folder.
    pub root: Option<String>,
    /// Why the last refresh failed, while the index is not current.
    pub error: Option<String>,
}

/// The index of each folder that was asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CodeStates {
    pub states: Vec<CodeIndexState>,
}

/// A commit, as the Git tab lists it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Commit {
    /// The full hash.
    pub hash: String,
    pub subject: String,
    pub author: String,
    /// When it was committed, ISO 8601.
    pub time: String,
    /// The lines it added and removed, against its first parent; binary files have none to count.
    pub added: u64,
    pub removed: u64,
}

/// A local branch: its name, when its last commit was made, and whether the folder is on it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Branch {
    pub name: String,
    pub time: String,
    pub current: bool,
}

/// The local branches of a folder's repository, the one with the newest commit first.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct BranchList {
    pub branches: Vec<Branch>,
}

/// The folder whose branches are asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ChangesBranchesParams {
    pub folder: String,
}

/// A page of the commits of HEAD, newest first along the first parent, and whether there are more.
/// For a search the commits are those that match, and `named` is the commit the query names, which
/// is not among them.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CommitLog {
    pub repository: bool,
    pub commits: Vec<Commit>,
    pub more: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub named: Option<Commit>,
}

/// A file that is new, by its path and its number of lines, none for a binary file.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct AddedFile {
    pub path: String,
    pub lines: Option<u64>,
}

/// What a folder's working tree has changed since a snapshot.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct FolderChanges {
    pub repository: bool,
    pub patch: String,
    pub added: Vec<AddedFile>,
    /// Where HEAD is now: the branch checked out, the commit when HEAD is detached, or null when the
    /// folder is not in a git repository. A client keeps a snapshot for each, so that a branch switch
    /// starts a new comparison and switching back restores the old one.
    pub head: Option<String>,
}

/// The text of a file.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Text {
    pub text: String,
}

/// One entry of a folder.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DirEntry {
    pub name: String,
    pub is_dir: bool,
    pub mtime_ms: f64,
}

/// What a folder holds.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Entries {
    pub entries: Vec<DirEntry>,
}

/// A program of Synapse that the page may have run.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum CliBinary {
    SynapsePipeline,
    Synapse,
}

/// A run of a program of Synapse: its arguments and what it reads.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CliParams {
    pub binary: CliBinary,
    pub args: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stdin: Option<String>,
}

/// How a run of a program ended and what it printed.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CliResult {
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
}

// ---------------------------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------------------------

/// The settings of the app.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AppConfig {
    pub work_dir: Option<String>,
    pub definition_paths: Vec<String>,
    pub default_harness: Option<Harness>,
    pub default_models: BTreeMap<Harness, String>,
    /// The effort each harness is asked for when nothing says another; none is its own default.
    pub default_efforts: BTreeMap<Harness, String>,
    pub env: BTreeMap<String, String>,
    pub recent_vaults: Vec<String>,
    pub terminal_folder: Option<String>,
    /// The Home cards, in the order they show.
    pub home_cards: Vec<HomeCard>,
    /// Where the Home cards show, in the wide section and in each column.
    pub home_layout: HomeLayout,
    /// How the width of Home is shared between its two columns.
    pub home_columns: HomeColumns,
    /// How often every Home card is refreshed while the app runs, in hours.
    pub home_refresh_hours: u32,
    /// A CSS font list for the app's text, or none for the built-in one.
    pub app_font: Option<String>,
    /// A CSS font list for the terminals, or none for the built-in one.
    pub terminal_font: Option<String>,
    /// The app's text size in pixels before the scale.
    pub app_font_size: u32,
    /// The terminals' text size in pixels before the scale.
    pub terminal_font_size: u32,
    /// A percentage over both sizes.
    pub font_scale: u32,
    /// Whether the app shows a system notification when a run starts waiting for a person.
    pub notify_when_waiting: bool,
    /// Whether the icon of the brain glows in the rail when the brain is used.
    pub brain_glow: bool,
}

/// Where the Home cards show: ids top to bottom, in the wide section and in each column.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct HomeLayout {
    #[serde(default)]
    pub wide: Vec<String>,
    pub left: Vec<String>,
    pub right: Vec<String>,
}

/// How the width of Home is shared between the two columns.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum HomeColumns {
    Equal,
    #[default]
    LeftWider,
    RightWider,
}

/// A Home card: a pipeline whose last result shows on Home, or a view or report of the vault whose
/// rows show there. Exactly one of `pipeline`, `vault_view` and `vault_report` is set.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct HomeCard {
    pub id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pipeline: Option<String>,
    /// The id of the view.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub vault_view: Option<String>,
    /// The id of the report.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub vault_report: Option<String>,
    pub title: String,
    /// The run's input; null when the pipeline declares none.
    #[serde(default)]
    pub input: Value,
    pub view: HomeView,
}

/// How a card shows its result: a list of a `list` field's items, tiles of `integer` fields, or the
/// summary as Markdown.
// A config value read a few times per refresh: its size does not matter, plain fields keep the
// serde shape and the pattern matches simple.
#[allow(clippy::large_enum_variant)]
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "layout", rename_all = "lowercase")]
pub enum HomeView {
    List {
        items: String,
        title: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        subtitle: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        link: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        badge: Option<String>,
        /// A field of an item: `good`, `bad`, `warn` or `neutral`.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        tone: Option<String>,
        /// A field of an item: a second http(s) link.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        link2: Option<String>,
        /// 1 to 40 characters, required when `link2` is set.
        #[serde(
            default,
            rename = "link2Label",
            skip_serializing_if = "Option::is_none"
        )]
        link2_label: Option<String>,
        /// A field of an item: longer text, shown folded under the row.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        details: Option<String>,
        /// 1 to 40 characters, required when `details` is set.
        #[serde(
            default,
            rename = "detailsLabel",
            skip_serializing_if = "Option::is_none"
        )]
        details_label: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        group: Option<String>,
    },
    Tiles {
        tiles: Vec<HomeTile>,
    },
    Text,
}

/// One number on a `Tiles` card.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct HomeTile {
    pub field: String,
    pub label: String,
    /// A `string` field of the data: `good`, `bad`, `warn` or `neutral`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tone: Option<String>,
}

/// The settings to change; what is absent stays as it is.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AppConfigPatch {
    #[serde(
        default,
        deserialize_with = "some",
        skip_serializing_if = "Option::is_none"
    )]
    pub work_dir: Option<Option<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub definition_paths: Option<Vec<String>>,
    #[serde(
        default,
        deserialize_with = "some",
        skip_serializing_if = "Option::is_none"
    )]
    pub default_harness: Option<Option<Harness>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default_models: Option<BTreeMap<Harness, String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default_efforts: Option<BTreeMap<Harness, String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub env: Option<BTreeMap<String, String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub recent_vaults: Option<Vec<String>>,
    #[serde(
        default,
        deserialize_with = "some",
        skip_serializing_if = "Option::is_none"
    )]
    pub terminal_folder: Option<Option<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub home_cards: Option<Vec<HomeCard>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub home_layout: Option<HomeLayout>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub home_columns: Option<HomeColumns>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub home_refresh_hours: Option<u32>,
    #[serde(
        default,
        deserialize_with = "some",
        skip_serializing_if = "Option::is_none"
    )]
    pub app_font: Option<Option<String>>,
    #[serde(
        default,
        deserialize_with = "some",
        skip_serializing_if = "Option::is_none"
    )]
    pub terminal_font: Option<Option<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app_font_size: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub terminal_font_size: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_scale: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub notify_when_waiting: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub brain_glow: Option<bool>,
}

/// A member that may be set to `null`, told apart from one that is absent.
fn some<'de, D, T>(deserializer: D) -> Result<Option<Option<T>>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    Option::<T>::deserialize(deserializer).map(Some)
}

/// The folders the settings lead to.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AppPaths {
    pub definition_dirs: Vec<String>,
    pub records_dir: Option<String>,
}

/// The settings and the folders that follow from them.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ConfigAnswer {
    pub config: AppConfig,
    pub paths: AppPaths,
}

/// A change of the settings.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ConfigSet {
    pub patch: AppConfigPatch,
}

// ---------------------------------------------------------------------------------------------
// The projects and the conventions
// ---------------------------------------------------------------------------------------------

/// A project the vault's notes belong to: its name and the prefix of its ids.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Project {
    pub name: String,
    pub prefix: String,
}

/// The projects and the file that lists them.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ProjectList {
    pub projects: Vec<Project>,
    pub file: String,
}

/// The part of Synapse a convention belongs to.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub enum ConventionGroup {
    Vault,
    #[serde(rename = "Code graph")]
    CodeGraph,
    Prompts,
}

/// One entry of a convention's file.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ConventionEntry {
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

/// A list Synapse keeps in the configuration folder, with what it holds.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Convention {
    pub id: String,
    pub group: ConventionGroup,
    pub title: String,
    pub about: String,
    pub file: String,
    pub exists: bool,
    pub editable: bool,
    pub entries: Vec<ConventionEntry>,
    pub problem: Option<String>,
}

/// Every convention.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ConventionList {
    pub conventions: Vec<Convention>,
}

/// Which of the two registries.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum RegistryKind {
    Projects,
    Conventions,
}

/// The registry that is asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RegistryListParams {
    pub kind: RegistryKind,
}

/// A project to add, or an entry to add to a convention.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum RegistryAddParams {
    Projects { name: String, prefix: String },
    Conventions { id: String, entry: String },
}

/// An entry to take out of the registry.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RegistryRemoveParams {
    pub kind: RegistryKind,
    pub id: String,
    pub entry: String,
}

/// A registry as it stands.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum RegistryAnswer {
    Projects { list: ProjectList },
    Conventions { list: ConventionList },
}

/// The conventions after an entry was taken out.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ConventionsAnswer {
    pub kind: RegistryKind,
    pub list: ConventionList,
}

// ---------------------------------------------------------------------------------------------
// What the harnesses know
// ---------------------------------------------------------------------------------------------

/// The harness whose models are asked for; with `refresh` they are read from it again.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ModelsParams {
    pub harness: Harness,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub refresh: Option<bool>,
}

/// A model a harness can be asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ModelOption {
    pub id: String,
    pub provider: Option<String>,
    pub available: bool,
    pub detail: Option<String>,
}

/// The models of a harness.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelCatalog {
    pub models: Vec<ModelOption>,
    pub note: Option<String>,
    pub read_at: Option<String>,
}

/// What of a harness's history is asked for.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum HistoryKind {
    Sessions,
    Workspaces,
}

/// A request for the history of every harness.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct HistoryParams {
    pub what: HistoryKind,
}

/// A session a harness kept, and the folder it ran in.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PastSession {
    pub id: String,
    pub path: String,
    pub title: Option<String>,
    pub last_used: Option<String>,
}

/// A folder a harness has worked in.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Workspace {
    pub path: String,
    pub last_used: Option<String>,
}

/// A list for each harness.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "PascalCase")]
pub struct ByHarness<T> {
    pub claude: Vec<T>,
    pub codex: Vec<T>,
    pub opencode: Vec<T>,
}

/// The sessions or the folders that were asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "what", rename_all = "lowercase")]
pub enum HistoryAnswer {
    Sessions { sessions: ByHarness<PastSession> },
    Workspaces { workspaces: ByHarness<Workspace> },
}

// ---------------------------------------------------------------------------------------------
// An agent writes something
// ---------------------------------------------------------------------------------------------

/// The kinds of definition that can be previewed before they are saved.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum DefinitionDraftKind {
    Pipeline,
    System,
    Agent,
    Prompt,
}

/// The kinds of definition an agent can be asked to write.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum DefinitionKind {
    Pipeline,
    System,
    Agent,
    Prompt,
    View,
    Report,
    Schema,
}

/// The kind of note an agent is asked to write.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum NoteKind {
    Note,
    Task,
    Design,
}

/// A definition that another can name.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct DefinitionName {
    pub name: String,
    pub kind: DefinitionKind,
}

/// What an agent is asked to write. `run` is the client's id of the run, by which it is watched and
/// stopped.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "kebab-case")]
pub enum AgentRunParams {
    Definition {
        what: DefinitionKind,
        prompt: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        harness: Option<Harness>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        model: Option<String>,
        /// The effort it is asked for; the default effort of the harness when absent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        effort: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        current: Option<String>,
        definitions: Vec<DefinitionName>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        run: Option<String>,
    },
    Note {
        what: NoteKind,
        prompt: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        harness: Option<Harness>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        model: Option<String>,
        /// The effort it is asked for; the default effort of the harness when absent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        effort: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        project: Option<String>,
        /// The schema the note declares, whose starting note it is written from.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        schema: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        run: Option<String>,
    },
    NoteEdit {
        path: String,
        prompt: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        harness: Option<Harness>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        model: Option<String>,
        /// The effort it is asked for; the default effort of the harness when absent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        effort: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        run: Option<String>,
    },
    RunInput {
        pipeline: String,
        prompt: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        harness: Option<Harness>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        model: Option<String>,
        /// The effort it is asked for; the default effort of the harness when absent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        effort: Option<String>,
        /// The JSON in the editor now, which the description may add to.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        current: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        run: Option<String>,
    },
}

/// Ends the agent run the client started with this id.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct StopRunParams {
    pub run: String,
}

/// A note before and after an agent's change, and the other notes that moved with it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct NoteEdit {
    pub before: String,
    pub after: String,
    /// The other notes that changed, appeared or went while the agent ran.
    pub touched: Vec<String>,
}

/// What the agent wrote, by the kind of the request.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "kebab-case")]
pub enum AgentRunAnswer {
    Definition { text: String },
    Note { path: String },
    NoteEdit { edit: NoteEdit },
    RunInput { text: String },
}

/// What a task note's status may be.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq)]
pub enum NoteStatus {
    #[serde(rename = "TODO")]
    Todo,
    #[serde(rename = "IN-PROGRESS")]
    InProgress,
    #[serde(rename = "REVIEW")]
    Review,
    #[serde(rename = "DONE")]
    Done,
    #[serde(rename = "CANCELED")]
    Canceled,
}

impl NoteStatus {
    /// The status as a note's frontmatter has it.
    pub fn as_str(self) -> &'static str {
        match self {
            NoteStatus::Todo => "TODO",
            NoteStatus::InProgress => "IN-PROGRESS",
            NoteStatus::Review => "REVIEW",
            NoteStatus::Done => "DONE",
            NoteStatus::Canceled => "CANCELED",
        }
    }
}

/// A task note and the status a person sets it to.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct NoteStatusParams {
    pub path: String,
    pub status: NoteStatus,
}

/// An agent's change of a note to take back: the text before it and the text it left.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct NoteRestoreParams {
    pub path: String,
    pub before: String,
    pub after: String,
}

// ---------------------------------------------------------------------------------------------
// Definitions
// ---------------------------------------------------------------------------------------------

/// A definition that is not saved.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct DraftDefinition {
    pub kind: DefinitionDraftKind,
    pub name: String,
    pub text: String,
}

/// The draft to preview.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct PreviewParams {
    pub draft: DraftDefinition,
}

/// A file of a definition that is to be made.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum NewDefinition {
    Definition { name: String, text: String },
}

/// A change to the files of the definitions.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "mode", rename_all = "lowercase")]
pub enum DefinitionWriteParams {
    Create {
        #[serde(flatten)]
        item: NewDefinition,
    },
    /// Refused when the file is not what the caller read.
    Replace {
        path: String,
        previous: String,
        text: String,
    },
    /// A definition file is removed.
    Delete { path: String },
}

/// The path of the file that was written.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct WrittenPath {
    pub path: String,
}

/// Whether a definition of the vault is a view or a report.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ViewKind {
    View,
    Report,
}

/// A view or report in `<vault>/.synapse/views/<id>.synapse` or `<vault>/.synapse/reports/<id>.synapse`:
/// the id is the only part of the path that is given.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "mode", rename_all = "lowercase")]
pub enum ViewWriteParams {
    /// Refused when the file is there.
    New {
        kind: ViewKind,
        id: String,
        text: String,
    },
    /// Refused when the file is not what the caller read.
    Replace {
        kind: ViewKind,
        id: String,
        previous: String,
        text: String,
    },
    Delete {
        kind: ViewKind,
        id: String,
    },
}

/// A note schema in `<vault>/.synapse/schema/<id>.synapse`, or with the target `override` the vault's
/// override of a shipped schema in `<vault>/.synapse/schema-overrides/<id>.synapse`: the id is the
/// only part of the path that is given. A new schema is made by `synapse schema new`, never by this
/// message; a new override is.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "mode", rename_all = "lowercase")]
pub enum SchemaWriteParams {
    /// Refused when the file is there. Only an override is created.
    Create {
        target: SchemaTarget,
        id: String,
        text: String,
    },
    /// Refused when the file is not what the caller read.
    Replace {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        target: Option<SchemaTarget>,
        id: String,
        previous: String,
        text: String,
    },
    Delete {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        target: Option<SchemaTarget>,
        id: String,
    },
}

/// What `schema.write` writes: a schema of the vault, or the vault's override of a shipped schema.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum SchemaTarget {
    Schema,
    Override,
}

/// The folders of a Home card: the one its runs work in and the one they are recorded in.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CardFolders {
    pub path: String,
    pub records: String,
}

// ---------------------------------------------------------------------------------------------
// Home cards
// ---------------------------------------------------------------------------------------------

/// The Home card whose scratchpad folder is asked for.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct HomeFolderParams {
    pub card: String,
}

// ---------------------------------------------------------------------------------------------
// Runs of a pipeline
// ---------------------------------------------------------------------------------------------

/// A pipeline to run.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RunStartParams {
    pub pipeline: String,
    #[serde(default)]
    pub input: Value,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<String>,
    /// The run's name; the engine checks it.
    #[serde(default, rename = "runName", skip_serializing_if = "Option::is_none")]
    pub run_name: Option<String>,
    /// A Home card's records folder: the run is recorded under it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub records: Option<String>,
}

/// A run, by the id the engine gave it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ExecutionId {
    pub execution_id: String,
}

/// What a person tells a run that waits without a terminal: text, or to take the edge it waits on.
/// Exactly one of the two.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RunAnswerParams {
    pub id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub take: Option<bool>,
}

/// The run that `run.pause` holds, `run.resume` lets go on and `run.continue` goes on with.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RunPauseParams {
    pub id: String,
}

/// What `run.answer`, `run.pause`, `run.resume` and `run.continue` answer when the command did it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Answered {
    pub ok: bool,
}

/// What a running pipeline is asked over its socket.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "command", rename_all = "lowercase")]
pub enum RunRequest {
    Info,
    State,
    Pipeline,
    Events {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        after: Option<u64>,
    },
    Query {
        expression: Value,
    },
}

/// A question for a run.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct RunAskParams {
    pub execution_id: String,
    pub request: RunRequest,
    /// The records folder of a Home card whose run this is.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub records: Option<String>,
}

/// What the run answered: `ok` with a result, or not with why.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RunAnswer {
    pub ok: bool,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub result: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

fn present<'de, D: serde::Deserializer<'de>>(deserializer: D) -> Result<Option<Value>, D::Error> {
    Value::deserialize(deserializer).map(Some)
}

// ---------------------------------------------------------------------------------------------
// The folder of a vault
// ---------------------------------------------------------------------------------------------

/// What the folder of a vault holds.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct VaultInfo {
    pub path: String,
    pub exists: bool,
    pub has_index: bool,
    pub is_git: bool,
    pub notes: u64,
    pub capped: bool,
}

/// One image of the vault, by its vault-relative path.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct VaultImageParams {
    pub path: String,
}

/// An image of the vault: its MIME type and its bytes as base64.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct VaultImage {
    pub mime: String,
    pub base64: String,
}

// ---------------------------------------------------------------------------------------------
// The host itself
// ---------------------------------------------------------------------------------------------

/// How one check of `doctor` went.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum FindingStatus {
    Ok,
    Warn,
    Fail,
}

/// One check of `doctor`.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct DoctorFinding {
    pub key: String,
    pub name: String,
    pub status: FindingStatus,
    pub detail: String,
    pub value: String,
}

/// How many checks went each way.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Counts {
    pub ok: u64,
    pub warn: u64,
    pub fail: u64,
}

/// Every check of `doctor` and the counts of them.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Diagnosis {
    pub findings: Vec<DoctorFinding>,
    pub counts: Counts,
}

/// The Synapse this app would install.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BundledSynapse {
    pub version: Option<String>,
    pub hook: Option<String>,
    pub content_root: Option<String>,
    pub pipeline_root: Option<String>,
}

/// What a harness has installed of Synapse, against the Synapse of this app.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum IntegrationState {
    Absent,
    Current,
    /// Another Synapse than the app's, not a newer one.
    Different,
    /// The hook it names is not there.
    Broken,
    /// Installed, with no Synapse of the app to compare it with.
    Installed,
    Newer,
}

/// One harness and what it has installed.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Integration {
    pub harness: Harness,
    pub state: IntegrationState,
    pub hook: Option<String>,
    pub version: Option<String>,
}

/// The Synapse of the app and what every harness has.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Integrations {
    pub bundled: BundledSynapse,
    pub harnesses: Vec<Integration>,
}

// ---------------------------------------------------------------------------------------------
// Terminal sessions
// ---------------------------------------------------------------------------------------------

/// What a terminal session runs.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
pub enum TerminalKind {
    Shell,
    Pipeline,
    Claude,
    Codex,
    Opencode,
    /// Only a start: opens the harness session of a run that waits without a terminal
    /// (`synapse-pipeline attach`). The session it gives is a `Pipeline` one of that run.
    Attach,
}

/// A terminal session to start.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct TerminalStartParams {
    pub session: String,
    pub title: String,
    pub kind: TerminalKind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pipeline: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub input: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resume: Option<String>,
    /// The name of a pipeline run; the engine checks it.
    #[serde(default, rename = "runName", skip_serializing_if = "Option::is_none")]
    pub run_name: Option<String>,
    /// The run an `Attach` terminal opens the waiting session of.
    #[serde(
        default,
        rename = "executionId",
        skip_serializing_if = "Option::is_none"
    )]
    pub execution_id: Option<String>,
    pub cols: u16,
    pub rows: u16,
}

/// The session to attach to, and the size of the client's terminal.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct TerminalAttachParams {
    pub session: String,
    pub cols: u16,
    pub rows: u16,
}

/// A terminal session as a client sees it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TerminalInfo {
    pub session: String,
    pub title: String,
    pub kind: TerminalKind,
    pub cwd: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pipeline: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub execution_id: Option<String>,
    /// Whether the app loaded its own Synapse into the harness.
    pub loaded: bool,
    /// What the person is told of how the session was started; empty when there is nothing to say.
    pub note: String,
    pub exited: Option<i32>,
}

/// The sessions of the client.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct TerminalList {
    pub sessions: Vec<TerminalInfo>,
}

/// The session to close.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct TerminalCloseParams {
    pub session: String,
}

// ---------------------------------------------------------------------------------------------
// The rules of the parameters
// ---------------------------------------------------------------------------------------------

macro_rules! no_rules {
    ($($type:ty),* $(,)?) => { $(impl Validate for $type {})* };
}

no_rules!(
    Value,
    Nothing,
    PathParams,
    CliParams,
    ConfigSet,
    RegistryListParams,
    ModelsParams,
    HistoryParams
);

impl Validate for RegistryAddParams {
    fn check(&self) -> Result<(), String> {
        match self {
            RegistryAddParams::Projects { name, prefix } => {
                within("a project name", name, 1, 64)?;
                within("a prefix", prefix, 1, 32)
            }
            RegistryAddParams::Conventions { id, entry } => {
                within("an id", id, 1, 64)?;
                within("an entry", entry, 1, 1000)
            }
        }
    }
}

impl Validate for RegistryRemoveParams {
    fn check(&self) -> Result<(), String> {
        within("an id", &self.id, 1, 64)?;
        within("an entry", &self.entry, 1, 1000)
    }
}

fn agent_choice(model: &Option<String>, effort: &Option<String>) -> Result<(), String> {
    if let Some(model) = model {
        named("model", is_model_name(model), model)?;
    }
    match effort {
        Some(effort) => named("effort", is_variant_name(effort), effort),
        None => Ok(()),
    }
}

fn run_choice(run: &Option<String>) -> Result<(), String> {
    match run {
        Some(run) => named("run id", is_execution_id(run), run),
        None => Ok(()),
    }
}

impl Validate for AgentRunParams {
    fn check(&self) -> Result<(), String> {
        match self {
            AgentRunParams::Definition {
                prompt,
                model,
                effort,
                current,
                definitions,
                run,
                ..
            } => {
                within("the prompt", prompt, 1, 20_000)?;
                agent_choice(model, effort)?;
                run_choice(run)?;
                if let Some(current) = current {
                    at_most("the text", current, DRAFT)?;
                }
                if definitions.len() > 1000 {
                    return Err("at most 1000 definitions".into());
                }
                for definition in definitions {
                    named(
                        "definition name",
                        is_definition_name(&definition.name),
                        &definition.name,
                    )?;
                }
                Ok(())
            }
            AgentRunParams::Note {
                prompt,
                model,
                effort,
                project,
                schema,
                run,
                ..
            } => {
                within("the prompt", prompt, 1, 20_000)?;
                agent_choice(model, effort)?;
                run_choice(run)?;
                if let Some(id) = schema {
                    named("schema id", is_schema_id(id), id)?;
                }
                match project {
                    Some(project) => within("the project", project, 1, 64),
                    None => Ok(()),
                }
            }
            AgentRunParams::NoteEdit {
                path,
                prompt,
                model,
                effort,
                run,
                ..
            } => {
                within("the path", path, 1, 1024)?;
                within("the prompt", prompt, 1, 20_000)?;
                run_choice(run)?;
                agent_choice(model, effort)
            }
            AgentRunParams::RunInput {
                pipeline,
                prompt,
                model,
                effort,
                current,
                run,
                ..
            } => {
                named("definition name", is_definition_name(pipeline), pipeline)?;
                within("the prompt", prompt, 1, 20_000)?;
                if let Some(current) = current {
                    at_most("the text", current, DRAFT)?;
                }
                agent_choice(model, effort)?;
                run_choice(run)
            }
        }
    }
}

impl Validate for NoteStatusParams {
    fn check(&self) -> Result<(), String> {
        within("the path", &self.path, 1, 1024)
    }
}

impl Validate for NoteRestoreParams {
    fn check(&self) -> Result<(), String> {
        within("the path", &self.path, 1, 1024)?;
        at_most("the text", &self.before, DRAFT)?;
        at_most("the text", &self.after, DRAFT)
    }
}

impl Validate for PreviewParams {
    fn check(&self) -> Result<(), String> {
        named(
            "definition name",
            is_definition_name(&self.draft.name),
            &self.draft.name,
        )?;
        at_most("the text", &self.draft.text, DRAFT)
    }
}

impl Validate for DefinitionWriteParams {
    fn check(&self) -> Result<(), String> {
        match self {
            DefinitionWriteParams::Create {
                item: NewDefinition::Definition { name, text },
            } => {
                named("definition name", is_definition_name(name), name)?;
                at_most("the text", text, DRAFT)
            }
            DefinitionWriteParams::Replace { previous, text, .. } => {
                at_most("the text", previous, DRAFT)?;
                at_most("the text", text, DRAFT)
            }
            DefinitionWriteParams::Delete { .. } => Ok(()),
        }
    }
}

impl Validate for ViewWriteParams {
    fn check(&self) -> Result<(), String> {
        match self {
            ViewWriteParams::New { id, text, .. } => {
                named("view id", is_definition_name(id), id)?;
                at_most("the text", text, DRAFT)
            }
            ViewWriteParams::Replace {
                id, previous, text, ..
            } => {
                named("view id", is_definition_name(id), id)?;
                at_most("the text", previous, DRAFT)?;
                at_most("the text", text, DRAFT)
            }
            ViewWriteParams::Delete { id, .. } => named("view id", is_definition_name(id), id),
        }
    }
}

impl Validate for SchemaWriteParams {
    fn check(&self) -> Result<(), String> {
        match self {
            SchemaWriteParams::Create { target, id, text } => {
                if *target != SchemaTarget::Override {
                    return Err(
                        "only an override is created; a schema is made by synapse schema new"
                            .to_string(),
                    );
                }
                named("schema id", is_schema_id(id), id)?;
                at_most("the text", text, DRAFT)
            }
            SchemaWriteParams::Replace {
                id, previous, text, ..
            } => {
                named("schema id", is_schema_id(id), id)?;
                at_most("the text", previous, DRAFT)?;
                at_most("the text", text, DRAFT)
            }
            SchemaWriteParams::Delete { id, .. } => named("schema id", is_schema_id(id), id),
        }
    }
}

impl Validate for RunStartParams {
    fn check(&self) -> Result<(), String> {
        let ok = self
            .pipeline
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphabetic())
            && self
                .pipeline
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '_');
        named("pipeline name", ok, &self.pipeline)?;
        run_name_ok(self.run_name.as_deref())
    }
}

/// A run's name is 1 to 480 bytes with no NUL; the engine checks the rest.
fn run_name_ok(name: Option<&str>) -> Result<(), String> {
    match name {
        Some(name) if name.is_empty() || name.len() > 480 || name.contains('\0') => {
            Err("the run name is 1 to 480 bytes with no NUL".into())
        }
        _ => Ok(()),
    }
}

impl Validate for StopRunParams {
    fn check(&self) -> Result<(), String> {
        named("run id", is_execution_id(&self.run), &self.run)
    }
}

impl Validate for HomeFolderParams {
    fn check(&self) -> Result<(), String> {
        if is_execution_id(&self.card) {
            Ok(())
        } else {
            Err("a card id is 1 to 64 letters, digits, - or _".into())
        }
    }
}

impl Validate for ExecutionIdParams {
    fn check(&self) -> Result<(), String> {
        named(
            "run id",
            is_execution_id(&self.execution_id),
            &self.execution_id,
        )
    }
}

impl Validate for RunAnswerParams {
    fn check(&self) -> Result<(), String> {
        named("run id", is_execution_id(&self.id), &self.id)?;
        match (&self.text, self.take) {
            (Some(text), None) => within("the answer", text, 1, 200_000),
            (None, Some(true)) => Ok(()),
            _ => Err("give either text or take".into()),
        }
    }
}

impl Validate for RunPauseParams {
    fn check(&self) -> Result<(), String> {
        named("run id", is_execution_id(&self.id), &self.id)
    }
}

impl Validate for RunAskParams {
    fn check(&self) -> Result<(), String> {
        named(
            "run id",
            is_execution_id(&self.execution_id),
            &self.execution_id,
        )
    }
}

/// A commit named by a page: 7 to 64 hexadecimal digits, so that git never reads it as an option.
pub fn is_commit_id(id: &str) -> bool {
    (7..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

impl Validate for ChangesLogParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)?;
        if !(1..=200).contains(&self.limit) {
            return Err(format!("{} is not a limit from 1 to 200", self.limit));
        }
        if let Some(query) = &self.query {
            // Counted in UTF-16 units, as the page and the Node host count.
            if !(1..=200).contains(&query.encode_utf16().count()) {
                return Err("the query is 1 to 200 characters".into());
            }
        }
        match &self.before {
            Some(before) => named("commit", is_commit_id(before), before),
            None => Ok(()),
        }
    }
}

impl Validate for ChangesCommitParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)?;
        named("commit", is_commit_id(&self.commit), &self.commit)?;
        match &self.path {
            Some(path) => within("the path", path, 1, 4096),
            None => Ok(()),
        }
    }
}

impl Validate for ChangesFileParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)?;
        within("the path", &self.path, 1, 4096)?;
        match &self.at {
            Some(at) => named("commit", is_commit_id(at), at),
            None => Ok(()),
        }
    }
}

/// A git tree id: 40 hexadecimal digits, or 64 for a repository that uses SHA-256.
fn is_tree_id(id: &str) -> bool {
    (id.len() == 40 || id.len() == 64)
        && id
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

impl Validate for ChangesSnapshotParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)
    }
}

impl Validate for ChangesBranchesParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)
    }
}

impl Validate for ChangesPositionParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)
    }
}

impl Validate for ChangesDiffParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)?;
        named("snapshot", is_tree_id(&self.before), &self.before)?;
        match &self.path {
            Some(path) => within("the path", path, 1, 4096),
            None => Ok(()),
        }
    }
}

impl Validate for CodeStatesParams {
    fn check(&self) -> Result<(), String> {
        if !(1..=32).contains(&self.folders.len()) {
            return Err("there are 1 to 32 folders".into());
        }
        self.folders
            .iter()
            .try_for_each(|folder| within("the folder", folder, 1, 4096))
    }
}

impl Validate for CodeRefreshParams {
    fn check(&self) -> Result<(), String> {
        within("the folder", &self.folder, 1, 4096)
    }
}

impl Validate for VaultPathParams {
    fn check(&self) -> Result<(), String> {
        within("the path", &self.path, 1, 4096)
    }
}

impl Validate for VaultImageParams {
    fn check(&self) -> Result<(), String> {
        within("the path", &self.path, 1, 4096)
    }
}

fn session_ok(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

impl Validate for TerminalStartParams {
    fn check(&self) -> Result<(), String> {
        named("session name", session_ok(&self.session), &self.session)?;
        within("the title", &self.title, 1, 100)?;
        if let Some(cwd) = &self.cwd {
            within("the folder", cwd, 1, 4096)?;
        }
        if let Some(pipeline) = &self.pipeline {
            let ok = pipeline.len() <= 128
                && pipeline
                    .chars()
                    .next()
                    .is_some_and(|c| c.is_ascii_alphabetic())
                && pipeline
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_');
            named("pipeline name", ok, pipeline)?;
        }
        if let Some(resume) = &self.resume {
            let ok = resume.len() <= 128
                && resume
                    .chars()
                    .next()
                    .is_some_and(|c| c.is_ascii_alphanumeric())
                && resume
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-');
            named("session to resume", ok, resume)?;
        }
        run_name_ok(self.run_name.as_deref())?;
        if let Some(id) = &self.execution_id {
            named("run id", is_execution_id(id), id)?;
        }
        size_ok(self.cols, self.rows)
    }
}

fn size_ok(cols: u16, rows: u16) -> Result<(), String> {
    if (1..=1000).contains(&cols) && (1..=1000).contains(&rows) {
        Ok(())
    } else {
        Err("the size is 1 to 1000 columns and rows".into())
    }
}

impl Validate for TerminalAttachParams {
    fn check(&self) -> Result<(), String> {
        named("session name", session_ok(&self.session), &self.session)?;
        size_ok(self.cols, self.rows)
    }
}

impl Validate for TerminalCloseParams {
    fn check(&self) -> Result<(), String> {
        named("session name", session_ok(&self.session), &self.session)
    }
}

// ---------------------------------------------------------------------------------------------
// The table
// ---------------------------------------------------------------------------------------------

/// The table of requests, with what each takes and answers. It makes the list of names, and what the
/// tests do with each: read its example as its types and write it back.
macro_rules! messages {
    ($($name:literal => $params:ty, $result:ty;)*) => {
        /// Every request the host answers.
        pub const NAMES: &[&str] = &[$($name),*];

        fn round<T: serde::de::DeserializeOwned + Serialize>(value: &Value) -> Result<Value, String> {
            let typed: T = serde_json::from_value(value.clone()).map_err(|e| e.to_string())?;
            serde_json::to_value(typed).map_err(|e| e.to_string())
        }

        /// The example parameters of `name`, read as its type and written again.
        pub fn roundtrip_params(name: &str, value: &Value) -> Result<Value, String> {
            match name {
                $($name => round::<$params>(value),)*
                _ => Err(format!("there is no message {name}")),
            }
        }

        /// Whether the parameters are the type the message takes and keep to its rules.
        pub fn check_params(name: &str, value: &Value) -> Result<(), String> {
            match name {
                $($name => {
                    let typed: $params =
                        serde_json::from_value(value.clone()).map_err(|e| e.to_string())?;
                    Validate::check(&typed)
                })*
                _ => Err(format!("there is no message {name}")),
            }
        }

        /// The same for the result.
        pub fn roundtrip_result(name: &str, value: &Value) -> Result<Value, String> {
            match name {
                $($name => round::<$result>(value),)*
                _ => Err(format!("there is no message {name}")),
            }
        }

        /// Makes `handlers` answer `name` with `result`, once the parameters are read as the type the
        /// message takes. For the tests, which answer each message with its example.
        pub fn answer_with(handlers: &mut crate::dispatch::Handlers, name: &'static str, result: Value) {
            match name {
                $($name => handlers.on::<$params, $result, _, _>(name, move |_params| {
                    let result = result.clone();
                    async move {
                        serde_json::from_value::<$result>(result)
                            .map_err(|e| crate::dispatch::HostError::internal(e.to_string()))
                    }
                }),)*
                _ => panic!("there is no message {name}"),
            }
        }
    };
}

messages! {
    "fs.read" => PathParams, Text;
    "fs.list" => PathParams, Entries;
    "cli" => CliParams, CliResult;
    "config.get" => Nothing, ConfigAnswer;
    "config.set" => ConfigSet, ConfigAnswer;
    "registry.list" => RegistryListParams, RegistryAnswer;
    "registry.add" => RegistryAddParams, RegistryAnswer;
    "registry.remove" => RegistryRemoveParams, ConventionsAnswer;
    "models.get" => ModelsParams, ModelCatalog;
    "history.get" => HistoryParams, HistoryAnswer;
    "agent.run" => AgentRunParams, AgentRunAnswer;
    "agent.stop" => StopRunParams, ();
    "note.status" => NoteStatusParams, ();
    "note.restore" => NoteRestoreParams, ();
    "definition.preview" => PreviewParams, CliResult;
    "definition.write" => DefinitionWriteParams, WrittenPath;
    "view.write" => ViewWriteParams, WrittenPath;
    "schema.write" => SchemaWriteParams, WrittenPath;
    "run.start" => RunStartParams, ExecutionId;
    "run.stop" => ExecutionIdParams, ();
    "run.answer" => RunAnswerParams, Answered;
    "run.pause" => RunPauseParams, Answered;
    "run.resume" => RunPauseParams, Answered;
    "run.continue" => RunPauseParams, Answered;
    "run.ask" => RunAskParams, RunAnswer;
    "home.folder" => HomeFolderParams, CardFolders;
    "changes.snapshot" => ChangesSnapshotParams, SnapshotAnswer;
    "changes.position" => ChangesPositionParams, FolderPosition;
    "changes.diff" => ChangesDiffParams, FolderChanges;
    "changes.log" => ChangesLogParams, CommitLog;
    "changes.branches" => ChangesBranchesParams, BranchList;
    "changes.commit" => ChangesCommitParams, FolderChanges;
    "changes.file" => ChangesFileParams, ChangedFileBytes;
    "changes.open" => ChangesFileParams, ();
    "code.states" => CodeStatesParams, CodeStates;
    "code.refresh" => CodeRefreshParams, ();
    "vault.inspect" => VaultPathParams, VaultInfo;
    "vault.seed" => VaultPathParams, VaultInfo;
    "vault.image" => VaultImageParams, VaultImage;
    "terminal.start" => TerminalStartParams, TerminalInfo;
    "terminal.attach" => TerminalAttachParams, TerminalInfo;
    "terminal.list" => Nothing, TerminalList;
    "terminal.close" => TerminalCloseParams, ();
    "diagnose" => Nothing, Diagnosis;
    "integrations" => Nothing, Integrations;
}

/// The run to stop.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ExecutionIdParams {
    pub execution_id: String,
}
