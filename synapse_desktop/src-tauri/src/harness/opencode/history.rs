//! What OpenCode remembers of its own use: the folders and sessions of its database.

use crate::environment::Environment;
use crate::history::{title_of, CANDIDATES, MAX_WORKSPACES};
use crate::messages::{PastSession, Workspace};
use std::path::{Path, PathBuf};

/// The table the sessions are in: `session_v2` in the versions that have it, which holds every
/// session of the older `session` table as well, else `session`.
fn session_table(db: &rusqlite::Connection) -> &'static str {
    let has: Result<i64, _> = db.query_row(
        "select 1 from sqlite_master where type = 'table' and name = 'session_v2'",
        [],
        |row| row.get(0),
    );
    if has.is_ok() {
        "session_v2"
    } else {
        "session"
    }
}

/// The database OpenCode keeps its sessions in, whether or not it is there.
pub fn opencode_database(environment: &Environment) -> PathBuf {
    environment
        .var("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.join(".local").join("share"))
        .join("opencode")
        .join("opencode.db")
}

fn open_read_only(path: &Path) -> Option<rusqlite::Connection> {
    if !path.exists() {
        return None;
    }
    rusqlite::Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).ok()
}

/// The folders OpenCode has sessions in, the most recently used first. OpenCode asks for no
/// permission to work in a folder, so its sessions are what says where it has been.
pub fn opencode_workspaces(database: &Path) -> Vec<Workspace> {
    let Some(db) = open_read_only(database) else {
        return vec![];
    };
    let sql = format!(
        "select directory, max(time_updated) as used from {} where parent_id is null group by directory order by used desc limit ?1",
        session_table(&db)
    );
    let Ok(mut statement) = db.prepare(&sql) else {
        return vec![];
    };
    let rows = statement.query_map([(MAX_WORKSPACES * 2) as i64], |row| {
        Ok((
            row.get::<_, Option<String>>(0)?,
            row.get::<_, Option<f64>>(1)?,
        ))
    });
    rows.map(|rows| {
        rows.flatten()
            .filter_map(|(directory, used)| {
                let path = directory.filter(|d| !d.is_empty())?;
                Some(Workspace {
                    path,
                    last_used: used.map(|ms| crate::time::iso_millis(ms as i64)),
                })
            })
            .collect()
    })
    .unwrap_or_default()
}

/// The newest sessions of OpenCode's database, which holds a title for each, without the
/// archived ones.
pub fn opencode_sessions(database: &Path) -> Vec<PastSession> {
    let Some(db) = open_read_only(database) else {
        return vec![];
    };
    let sql = format!(
        "select id, directory, title, time_updated as used from {} where parent_id is null and directory <> '' and time_archived is null order by used desc limit ?1",
        session_table(&db)
    );
    let Ok(mut statement) = db.prepare(&sql) else {
        return vec![];
    };
    let rows = statement.query_map([CANDIDATES as i64], |row| {
        Ok((
            row.get::<_, Option<String>>(0)?,
            row.get::<_, Option<String>>(1)?,
            row.get::<_, Option<String>>(2)?,
            row.get::<_, Option<f64>>(3)?,
        ))
    });
    rows.map(|rows| {
        rows.flatten()
            .filter_map(|(id, directory, title, used)| {
                Some(PastSession {
                    id: id?,
                    path: directory?,
                    title: title.and_then(|t| title_of(&t)),
                    last_used: used.map(|ms| crate::time::iso_millis(ms as i64)),
                })
            })
            .collect()
    })
    .unwrap_or_default()
}

/// The folders OpenCode has sessions in, by its database on this machine.
pub fn opencode_workspaces_of(environment: &Environment) -> Vec<Workspace> {
    opencode_workspaces(&opencode_database(environment))
}

/// The newest sessions OpenCode kept on this machine.
pub fn opencode_sessions_of(environment: &Environment) -> Vec<PastSession> {
    opencode_sessions(&opencode_database(environment))
}
