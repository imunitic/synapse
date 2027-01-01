//! What the sessions that write or read the vault are allowed by name, in the harnesses that
//! allow a command only when it is listed.

/// The read-only commands the skills chain the synapse program with.
pub(crate) const HELPERS: [&str; 7] = ["ls", "head", "tail", "cat", "grep", "sort", "wc"];

/// The files the skills keep their lists in, which a session may read.
pub(crate) const LIST_FILES: [&str; 2] = ["~/.config/synapse/**", "~/.claude/synapse-*.conf"];

/// The only list a session may add to: the tag vocabulary. A project is chosen by a person, since it
/// names the folder and the prefix of every note after it, so `synapse-projects.conf` is read and never
/// changed here.
pub(crate) const TAG_FILES: [&str; 2] = [
    "~/.config/synapse/synapse-tag-vocabulary.conf",
    "~/.claude/synapse-tag-vocabulary.conf",
];
