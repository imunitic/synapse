//! The host of Synapse Desktop. The page and the host exchange the messages of `protocol` over a
//! `Link`; `messages` has the parameters and result of each request, written by hand to match the
//! shared JSON examples, and `dispatch` serves one connection. The other modules do what the
//! messages ask, family by family.

pub mod agent_runs;
pub mod agents;
pub mod app_links;
pub mod brain;
pub mod changes;
pub mod cli;
pub mod code_index;
pub mod config;
pub mod definitions;
pub mod dispatch;
pub mod efforts;
pub mod environment;
pub mod families;
pub mod guards;
pub mod handover;
pub mod history;
pub mod home_cards;
pub mod host;
pub mod inject;
pub mod link;
pub mod login_path;
pub mod messages;
pub mod models;
pub mod note_runs;
pub mod open_command;
pub mod open_file;
pub mod protocol;
pub mod pty;
pub mod registries;
pub mod run_input;
pub mod runs;
pub mod schemas;
pub mod screen;
pub mod status;
pub mod terminal;
pub mod terminal_bus;
pub mod terminal_links;
pub mod time;
pub mod topics;
pub mod transcripts;
pub mod usage;
pub mod usage_claude;
pub mod usage_codex;
pub mod usage_opencode;
pub mod vault;
pub mod views;
pub mod wrap;
