//! Note schemas of the vault are replaced and removed in the vault's `.synapse/schema/` folder, and
//! nowhere else. The same cases as the Node host's `schemas.test.ts`.

mod support;

use serde_json::json;
use std::fs;
use std::path::{Path, PathBuf};
use support::{environment, Host};
use synapse_desktop_host::messages::CliResult;
use synapse_desktop_host::protocol::ErrorCode;
use tempfile::{tempdir, TempDir};

/// A host whose `synapse config list` names the vault, with the vault's folder.
async fn host() -> (TempDir, PathBuf, Host) {
    let dir = tempdir().unwrap();
    let vault = dir.path().join("vault");
    fs::create_dir_all(&vault).unwrap();
    let host = Host::new(
        environment(dir.path(), &[]),
        &dir.path().join("config.json"),
    )
    .await;
    *host.result.lock().unwrap() = CliResult {
        code: 0,
        stdout: json!({ "settings": [{ "key": "SYNAPSE_VAULT_DIR", "value": vault }] }).to_string(),
        stderr: String::new(),
    };
    (dir, vault, host)
}

fn path_of(path: &Path) -> serde_json::Value {
    json!({ "path": path.to_string_lossy() })
}

/// A schema file of the vault with its text, as `synapse schema new` leaves it.
fn schema_file(vault: &Path, id: &str, text: &str) -> PathBuf {
    let path = vault
        .join(".synapse")
        .join("schema")
        .join(id.split_once('/').map_or(id, |(kind, _)| kind))
        .join(format!("{}.synapse", id.rsplit('/').next().unwrap_or(id)));
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(&path, text).unwrap();
    path
}

#[tokio::test]
async fn a_replace_writes_when_the_file_is_as_read_and_is_refused_when_it_changed() {
    let (_dir, vault, mut host) = host().await;
    let path = schema_file(&vault, "meeting-note/v1", "a");
    let saved = host
        .ask(
            "schema.write",
            json!({ "mode": "replace", "id": "meeting-note/v1", "previous": "a", "text": "b" }),
        )
        .await
        .unwrap();
    assert_eq!(saved, path_of(&path));
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
    assert_eq!(
        host.calls.lock().unwrap()[0].args,
        ["config", "list", "--format", "json"]
    );
    let changed = host
        .ask(
            "schema.write",
            json!({ "mode": "replace", "id": "meeting-note/v1", "previous": "a", "text": "c" }),
        )
        .await
        .unwrap_err();
    assert_eq!(changed.0, ErrorCode::Conflict);
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
}

#[tokio::test]
async fn a_new_schema_is_never_made() {
    let (_dir, vault, mut host) = host().await;
    let missing = host
        .ask(
            "schema.write",
            json!({ "mode": "replace", "id": "meeting-note/v1", "previous": "", "text": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(missing.0, ErrorCode::Forbidden);
    let new = host
        .ask(
            "schema.write",
            json!({ "mode": "new", "id": "meeting-note/v1", "text": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(new.0, ErrorCode::BadRequest);
    assert!(!vault.join(".synapse").exists());
}

#[tokio::test]
async fn a_delete_removes_the_file_and_leaves_the_others() {
    let (_dir, vault, mut host) = host().await;
    let path = schema_file(&vault, "meeting-note/v1", "x");
    schema_file(&vault, "meeting-note/v2", "y");
    let removed = host
        .ask(
            "schema.write",
            json!({ "mode": "delete", "id": "meeting-note/v1" }),
        )
        .await
        .unwrap();
    assert_eq!(removed, path_of(&path));
    assert!(!path.exists());
    let left: Vec<String> =
        fs::read_dir(vault.join(".synapse").join("schema").join("meeting-note"))
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().to_string())
            .collect();
    assert_eq!(left, ["v2.synapse"]);
}

#[tokio::test]
async fn an_id_that_is_not_one_is_refused() {
    let (_dir, _vault, mut host) = host().await;
    for params in [
        json!({ "mode": "replace", "id": "../escape/v1", "previous": "a", "text": "x" }),
        json!({ "mode": "replace", "id": "meeting-note", "previous": "a", "text": "x" }),
        json!({ "mode": "replace", "id": "meeting-note/", "previous": "a", "text": "x" }),
        json!({ "mode": "replace", "id": "/meeting-note/v1", "previous": "a", "text": "x" }),
        json!({ "mode": "replace", "id": "meeting note/v1", "previous": "a", "text": "x" }),
        json!({ "mode": "replace", "id": "", "previous": "a", "text": "x" }),
        json!({ "mode": "delete", "id": "../../Index" }),
        json!({ "mode": "delete", "id": "a/../../b" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{params}");
        assert!(error.1.contains("invalid parameters"), "{params}");
    }
    assert!(host.calls.lock().unwrap().is_empty());
}

#[tokio::test]
async fn the_ids_of_the_shipped_schemas_are_refused_even_when_the_vault_has_such_a_file() {
    let (_dir, vault, mut host) = host().await;
    for id in [
        "vault-note/v1",
        "vault-design-note/v1",
        "vault-task-note/v2",
    ] {
        let path = schema_file(&vault, id, "mine");
        for params in [
            json!({ "mode": "replace", "id": id, "previous": "mine", "text": "x" }),
            json!({ "mode": "delete", "id": id }),
        ] {
            let error = host.ask("schema.write", params.clone()).await.unwrap_err();
            assert_eq!(error.0, ErrorCode::Forbidden, "{params}");
        }
        assert_eq!(fs::read_to_string(&path).unwrap(), "mine");
    }
}

#[cfg(unix)]
#[tokio::test]
async fn a_link_does_not_lead_out_of_synapse_schema() {
    let (dir, vault, mut host) = host().await;
    let outside = dir.path().join("outside");
    fs::create_dir_all(outside.join("meeting-note")).unwrap();
    fs::write(outside.join("meeting-note").join("v1.synapse"), "outside").unwrap();
    let schema = vault.join(".synapse").join("schema");
    fs::create_dir_all(&schema).unwrap();
    // The kind's folder is a link out of the vault.
    std::os::unix::fs::symlink(outside.join("meeting-note"), schema.join("meeting-note")).unwrap();
    // A kind's folder that is a link to another folder of `.synapse/`.
    let views = vault.join(".synapse").join("views").join("other");
    fs::create_dir_all(&views).unwrap();
    fs::write(views.join("v1.synapse"), "a view").unwrap();
    std::os::unix::fs::symlink(&views, schema.join("other")).unwrap();
    for params in [
        json!({ "mode": "replace", "id": "meeting-note/v1", "previous": "outside", "text": "x" }),
        json!({ "mode": "delete", "id": "meeting-note/v1" }),
        json!({ "mode": "replace", "id": "other/v1", "previous": "a view", "text": "x" }),
        json!({ "mode": "delete", "id": "other/v1" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Forbidden, "{params}");
    }
    assert_eq!(
        fs::read_to_string(outside.join("meeting-note").join("v1.synapse")).unwrap(),
        "outside"
    );
    assert_eq!(
        fs::read_to_string(views.join("v1.synapse")).unwrap(),
        "a view"
    );
}

#[tokio::test]
async fn it_is_refused_when_no_vault_is_set_up() {
    let (_dir, _vault, mut host) = host().await;
    *host.result.lock().unwrap() = CliResult {
        code: 0,
        stdout: json!({ "settings": [] }).to_string(),
        stderr: String::new(),
    };
    let error = host
        .ask(
            "schema.write",
            json!({ "mode": "delete", "id": "meeting-note/v1" }),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::Conflict);
}

#[tokio::test]
async fn a_schema_is_never_created_only_an_override() {
    let (_dir, vault, mut host) = host().await;
    for params in [
        json!({ "mode": "create", "id": "meeting-note/v1", "text": "x" }),
        json!({ "mode": "create", "target": "schema", "id": "meeting-note/v1", "text": "x" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{params}");
        assert!(error.1.contains("invalid parameters"), "{params}");
    }
    assert!(!vault.join(".synapse").exists());
}

#[tokio::test]
async fn an_override_of_a_shipped_schema_is_created_replaced_and_deleted() {
    let (_dir, vault, mut host) = host().await;
    let path = vault
        .join(".synapse")
        .join("schema-overrides")
        .join("vault-task-note")
        .join("v1.synapse");
    let created = host
        .ask(
            "schema.write",
            json!({ "mode": "create", "target": "override", "id": "vault-task-note/v1", "text": "a" }),
        )
        .await
        .unwrap();
    assert_eq!(created, path_of(&path));
    assert_eq!(fs::read_to_string(&path).unwrap(), "a");
    let again = host
        .ask(
            "schema.write",
            json!({ "mode": "create", "target": "override", "id": "vault-task-note/v1", "text": "b" }),
        )
        .await
        .unwrap_err();
    assert_eq!(again.0, ErrorCode::Conflict);
    let replaced = host
        .ask(
            "schema.write",
            json!({ "mode": "replace", "target": "override", "id": "vault-task-note/v1",
                    "previous": "a", "text": "b" }),
        )
        .await
        .unwrap();
    assert_eq!(replaced, path_of(&path));
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
    let changed = host
        .ask(
            "schema.write",
            json!({ "mode": "replace", "target": "override", "id": "vault-task-note/v1",
                    "previous": "a", "text": "c" }),
        )
        .await
        .unwrap_err();
    assert_eq!(changed.0, ErrorCode::Conflict);
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
    let removed = host
        .ask(
            "schema.write",
            json!({ "mode": "delete", "target": "override", "id": "vault-task-note/v1" }),
        )
        .await
        .unwrap();
    assert_eq!(removed, path_of(&path));
    assert!(!path.exists());
}

#[tokio::test]
async fn an_override_leaves_a_schema_of_the_same_id_alone() {
    let (_dir, vault, mut host) = host().await;
    let schema = schema_file(&vault, "meeting-note/v1", "mine");
    for params in [
        json!({ "mode": "create", "target": "override", "id": "meeting-note/v1", "text": "x" }),
        json!({ "mode": "delete", "target": "override", "id": "meeting-note/v1" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Forbidden, "{params}");
    }
    assert_eq!(fs::read_to_string(&schema).unwrap(), "mine");
    assert!(!vault.join(".synapse").join("schema-overrides").exists());
}

#[tokio::test]
async fn an_override_id_that_is_not_one_is_refused() {
    let (_dir, _vault, mut host) = host().await;
    for params in [
        json!({ "mode": "create", "target": "override", "id": "../vault-note/v1", "text": "x" }),
        json!({ "mode": "create", "target": "override", "id": "vault-note", "text": "x" }),
        json!({ "mode": "delete", "target": "override", "id": "vault-note/../../b" }),
        json!({ "mode": "delete", "target": "other", "id": "vault-note/v1" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{params}");
        assert!(error.1.contains("invalid parameters"), "{params}");
    }
    assert!(host.calls.lock().unwrap().is_empty());
}

#[cfg(unix)]
#[tokio::test]
async fn a_link_does_not_lead_out_of_synapse_schema_overrides() {
    let (dir, vault, mut host) = host().await;
    let outside = dir.path().join("outside").join("vault-note");
    fs::create_dir_all(&outside).unwrap();
    fs::write(outside.join("v1.synapse"), "outside").unwrap();
    let overrides = vault.join(".synapse").join("schema-overrides");
    fs::create_dir_all(&overrides).unwrap();
    std::os::unix::fs::symlink(&outside, overrides.join("vault-note")).unwrap();
    for params in [
        json!({ "mode": "create", "target": "override", "id": "vault-note/v2", "text": "x" }),
        json!({ "mode": "replace", "target": "override", "id": "vault-note/v1",
                "previous": "outside", "text": "x" }),
        json!({ "mode": "delete", "target": "override", "id": "vault-note/v1" }),
    ] {
        let error = host.ask("schema.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Forbidden, "{params}");
    }
    let left: Vec<String> = fs::read_dir(&outside)
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    assert_eq!(left, ["v1.synapse"]);
    assert_eq!(
        fs::read_to_string(outside.join("v1.synapse")).unwrap(),
        "outside"
    );
}
