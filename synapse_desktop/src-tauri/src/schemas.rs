//! Writes the note schemas of the vault: `<vault>/.synapse/schema/<id>.synapse`, where an id such as
//! `meeting-note/v1` is a kind and a version, and the vault's overrides of the shipped schemas:
//! `<vault>/.synapse/schema-overrides/<id>.synapse`. The id is the only part of the path a client
//! gives, and the file found there must still be inside its folder once links are followed. A new
//! schema is made by `synapse schema new`; this only replaces or removes one. A new override is made
//! here. The ids of the shipped schemas are refused for a schema: a vault file under one of them is
//! an error for every note that declares it. An override takes only those ids.
//! The same as the Node host's `schemas.ts`.

use crate::cli::is_schema_id;
use crate::dispatch::HostError;
use crate::environment::resolve_inside;
use crate::messages::{SchemaTarget, SchemaWriteParams, WrittenPath};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

/// The kinds of the schemas the Synapse package ships.
const RESERVED_KINDS: [&str; 3] = ["vault-note", "vault-design-note", "vault-task-note"];

/// The vault's folder of note schemas.
pub fn schema_folder(vault: &Path) -> PathBuf {
    vault.join(".synapse").join("schema")
}

/// The vault's folder of overrides of the shipped schemas.
pub fn override_folder(vault: &Path) -> PathBuf {
    vault.join(".synapse").join("schema-overrides")
}

/// Creates, replaces or removes a note schema of the vault or an override of a shipped schema. A
/// create is refused when the file is there, a replace when the file no longer holds what the
/// caller read.
pub fn write_schema(vault: &Path, params: SchemaWriteParams) -> Result<WrittenPath, HostError> {
    let io = |e: std::io::Error| HostError::internal(e.to_string());
    let (target, id) = match &params {
        SchemaWriteParams::Create { target, id, .. } => (Some(*target), id.clone()),
        SchemaWriteParams::Replace { target, id, .. }
        | SchemaWriteParams::Delete { target, id } => (*target, id.clone()),
    };
    // The request's check refuses such an id too; this keeps the path safe for any other caller.
    if !is_schema_id(&id) {
        return Err(HostError::bad_request(format!("{id} is not a valid id")));
    }
    let overrides = target == Some(SchemaTarget::Override);
    let kind = id.split('/').next().unwrap_or_default();
    let shipped = RESERVED_KINDS.contains(&kind);
    if !overrides && shipped {
        return Err(HostError::forbidden(format!(
            "{id} is the id of a shipped schema"
        )));
    }
    if overrides && !shipped {
        return Err(HostError::forbidden(format!(
            "{id} is not the id of a shipped schema"
        )));
    }
    let folder = if overrides {
        override_folder(vault)
    } else {
        schema_folder(vault)
    };
    // Each part of the id is a part of the path, so that the path holds the system's own separator.
    let mut path = folder.clone();
    let mut parts = id.split('/').peekable();
    while let Some(part) = parts.next() {
        if parts.peek().is_some() {
            path.push(part);
        } else {
            path.push(format!("{part}.synapse"));
        }
    }
    let written = WrittenPath {
        path: path.to_string_lossy().to_string(),
    };
    match params {
        SchemaWriteParams::Create { text, .. } => {
            // The request's check refuses this too.
            if !overrides {
                return Err(HostError::bad_request(
                    "only an override is created; a schema is made by synapse schema new",
                ));
            }
            let parent = path.parent().unwrap_or(&folder);
            fs::create_dir_all(parent).map_err(io)?;
            let name = path.file_name().unwrap_or_default();
            let real = resolve_inside(&parent.to_string_lossy(), std::slice::from_ref(&folder))?
                .join(name);
            // `create_new` fails when the file is there: a new override never replaces one.
            match fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&real)
            {
                Ok(mut file) => file.write_all(text.as_bytes()).map_err(io)?,
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                    return Err(HostError::conflict(format!("{id} already has an override")));
                }
                Err(e) => return Err(io(e)),
            }
        }
        SchemaWriteParams::Delete { .. } => {
            fs::remove_file(resolve_inside(&path.to_string_lossy(), &[folder])?).map_err(io)?
        }
        SchemaWriteParams::Replace { previous, text, .. } => {
            let real = resolve_inside(&path.to_string_lossy(), &[folder])?;
            if fs::read_to_string(&real).map_err(io)? != previous {
                return Err(HostError::conflict(
                    "the file has changed since it was read",
                ));
            }
            fs::write(&real, text).map_err(io)?;
        }
    }
    Ok(written)
}
