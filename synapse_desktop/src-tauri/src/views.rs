//! Writes the views and reports of the vault: `<vault>/.synapse/views/<id>.synapse` and
//! `<vault>/.synapse/reports/<id>.synapse`. The id is the only part of the path a client gives, and
//! the file found there must still be inside `.synapse/` once links are followed. The same as the
//! Node host's `views.ts`.

use crate::config::is_definition_name;
use crate::dispatch::HostError;
use crate::environment::resolve_inside;
use crate::messages::{ViewKind, ViewWriteParams, WrittenPath};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

/// The folder of a kind, inside the vault's `.synapse/`.
pub fn view_folder(vault: &Path, kind: ViewKind) -> PathBuf {
    vault.join(".synapse").join(match kind {
        ViewKind::View => "views",
        ViewKind::Report => "reports",
    })
}

/// The folders of views and reports the file messages may read, as they read the folders of
/// definitions: the vault's `.synapse/views` and `.synapse/reports`, and the `views` and `reports`
/// of the Synapse package. Writes go only through `view.write`.
pub fn view_read_roots(vault: Option<&Path>, content_root: Option<&Path>) -> Vec<PathBuf> {
    let mut roots = Vec::new();
    if let Some(vault) = vault {
        roots.push(view_folder(vault, ViewKind::View));
        roots.push(view_folder(vault, ViewKind::Report));
    }
    if let Some(content) = content_root {
        roots.push(content.join("views"));
        roots.push(content.join("reports"));
    }
    roots
}

/// The real path of a file or folder, refused when it is not inside the vault's `.synapse/`.
fn inside(path: &Path, vault: &Path) -> Result<PathBuf, HostError> {
    resolve_inside(&path.to_string_lossy(), &[vault.join(".synapse")])
}

/// Makes, replaces or removes a view or report. A new file never replaces one, and a replace is
/// refused when the file no longer holds what the caller read.
pub fn write_view(vault: &Path, params: ViewWriteParams) -> Result<WrittenPath, HostError> {
    let io = |e: std::io::Error| HostError::internal(e.to_string());
    let (kind, id) = match &params {
        ViewWriteParams::New { kind, id, .. }
        | ViewWriteParams::Replace { kind, id, .. }
        | ViewWriteParams::Delete { kind, id } => (*kind, id.clone()),
    };
    // The request's check refuses such an id too; this keeps the path safe for any other caller.
    if !is_definition_name(&id) {
        return Err(HostError::bad_request(format!("{id} is not a valid id")));
    }
    let folder = view_folder(vault, kind);
    let path = folder.join(format!("{id}.synapse"));
    let written = WrittenPath {
        path: path.to_string_lossy().to_string(),
    };
    match params {
        ViewWriteParams::Delete { .. } => {
            fs::remove_file(inside(&path, vault)?).map_err(io)?;
        }
        ViewWriteParams::Replace { previous, text, .. } => {
            let real = inside(&path, vault)?;
            if fs::read_to_string(&real).map_err(io)? != previous {
                return Err(HostError::conflict(
                    "the file has changed since it was read",
                ));
            }
            fs::write(&real, text).map_err(io)?;
        }
        ViewWriteParams::New { text, .. } => {
            fs::create_dir_all(&folder).map_err(io)?;
            let real = inside(&folder, vault)?.join(format!("{id}.synapse"));
            // `create_new` fails when the file is there: a new view or report never replaces one.
            match fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&real)
            {
                Ok(mut file) => file.write_all(text.as_bytes()).map_err(io)?,
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                    return Err(HostError::conflict(format!("{id} already exists")));
                }
                Err(e) => return Err(io(e)),
            }
        }
    }
    Ok(written)
}
