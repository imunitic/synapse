//! Views and reports of the vault are written in the vault's `.synapse/` folder, and nowhere else.
//! The same cases as the Node host's `views.test.ts`.

mod support;

use serde_json::json;
use std::fs;
use std::path::Path;
use support::{environment, Host};
use synapse_desktop_host::messages::CliResult;
use synapse_desktop_host::protocol::ErrorCode;
use tempfile::{tempdir, TempDir};

/// A host whose `synapse config list` names the vault, with the vault's folder.
async fn host() -> (TempDir, std::path::PathBuf, Host) {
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

#[tokio::test]
async fn a_view_and_a_report_are_made_in_their_folders_of_synapse() {
    let (_dir, vault, mut host) = host().await;
    let view = vault.join(".synapse").join("views").join("Mine.synapse");
    let report = vault.join(".synapse").join("reports").join("Daily.synapse");
    let made = host
        .ask(
            "view.write",
            json!({ "mode": "new", "kind": "view", "id": "Mine", "text": "View Mine" }),
        )
        .await
        .unwrap();
    assert_eq!(made, path_of(&view));
    let made = host
        .ask(
            "view.write",
            json!({ "mode": "new", "kind": "report", "id": "Daily", "text": "Report Daily" }),
        )
        .await
        .unwrap();
    assert_eq!(made, path_of(&report));
    assert_eq!(fs::read_to_string(&view).unwrap(), "View Mine");
    assert_eq!(fs::read_to_string(&report).unwrap(), "Report Daily");
    assert_eq!(
        host.calls.lock().unwrap()[0].args,
        ["config", "list", "--format", "json"]
    );
}

#[tokio::test]
async fn a_new_file_never_replaces_one() {
    let (_dir, vault, mut host) = host().await;
    let new = |text: &str| json!({ "mode": "new", "kind": "view", "id": "Mine", "text": text });
    host.ask("view.write", new("first")).await.unwrap();
    let taken = host.ask("view.write", new("second")).await.unwrap_err();
    assert_eq!(taken.0, ErrorCode::Conflict);
    assert_eq!(
        fs::read_to_string(vault.join(".synapse").join("views").join("Mine.synapse")).unwrap(),
        "first"
    );
}

#[tokio::test]
async fn a_replace_writes_when_the_file_is_as_read_and_is_refused_when_it_changed() {
    let (_dir, vault, mut host) = host().await;
    let path = vault.join(".synapse").join("views").join("Mine.synapse");
    host.ask(
        "view.write",
        json!({ "mode": "new", "kind": "view", "id": "Mine", "text": "a" }),
    )
    .await
    .unwrap();
    let saved = host
        .ask(
            "view.write",
            json!({ "mode": "replace", "kind": "view", "id": "Mine", "previous": "a", "text": "b" }),
        )
        .await
        .unwrap();
    assert_eq!(saved, path_of(&path));
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
    let changed = host
        .ask(
            "view.write",
            json!({ "mode": "replace", "kind": "view", "id": "Mine", "previous": "a", "text": "c" }),
        )
        .await
        .unwrap_err();
    assert_eq!(changed.0, ErrorCode::Conflict);
    assert_eq!(fs::read_to_string(&path).unwrap(), "b");
}

#[tokio::test]
async fn a_delete_removes_the_file_and_leaves_the_others() {
    let (_dir, vault, mut host) = host().await;
    for id in ["Gone", "Kept"] {
        host.ask(
            "view.write",
            json!({ "mode": "new", "kind": "report", "id": id, "text": "x" }),
        )
        .await
        .unwrap();
    }
    let path = vault.join(".synapse").join("reports").join("Gone.synapse");
    let removed = host
        .ask(
            "view.write",
            json!({ "mode": "delete", "kind": "report", "id": "Gone" }),
        )
        .await
        .unwrap();
    assert_eq!(removed, path_of(&path));
    assert!(!path.exists());
    let left: Vec<String> = fs::read_dir(vault.join(".synapse").join("reports"))
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    assert_eq!(left, ["Kept.synapse"]);
}

#[tokio::test]
async fn an_id_that_is_not_one_and_a_kind_that_is_not_view_or_report_are_refused() {
    let (_dir, vault, mut host) = host().await;
    for params in [
        json!({ "mode": "new", "kind": "view", "id": "../escape", "text": "x" }),
        json!({ "mode": "new", "kind": "view", "id": "a/b", "text": "x" }),
        json!({ "mode": "new", "kind": "view", "id": "1abc", "text": "x" }),
        json!({ "mode": "new", "kind": "view", "id": "", "text": "x" }),
        json!({ "mode": "delete", "kind": "report", "id": "../../Index" }),
        json!({ "mode": "new", "kind": "pipeline", "id": "Mine", "text": "x" }),
    ] {
        let error = host.ask("view.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{params}");
        assert!(error.1.contains("invalid parameters"), "{params}");
    }
    assert!(host.calls.lock().unwrap().is_empty());
    assert!(!vault.join(".synapse").exists());
}

#[cfg(unix)]
#[tokio::test]
async fn a_link_does_not_lead_out_of_synapse() {
    let (dir, vault, mut host) = host().await;
    let outside = dir.path().join("outside");
    fs::create_dir_all(&outside).unwrap();
    fs::write(outside.join("Mine.synapse"), "outside").unwrap();
    fs::create_dir_all(vault.join(".synapse")).unwrap();
    std::os::unix::fs::symlink(&outside, vault.join(".synapse").join("views")).unwrap();
    for params in [
        json!({ "mode": "new", "kind": "view", "id": "Other", "text": "x" }),
        json!({ "mode": "replace", "kind": "view", "id": "Mine", "previous": "outside", "text": "x" }),
        json!({ "mode": "delete", "kind": "view", "id": "Mine" }),
    ] {
        let error = host.ask("view.write", params.clone()).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Forbidden, "{params}");
    }
    let left: Vec<String> = fs::read_dir(&outside)
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    assert_eq!(left, ["Mine.synapse"]);
    assert_eq!(
        fs::read_to_string(outside.join("Mine.synapse")).unwrap(),
        "outside"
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
            "view.write",
            json!({ "mode": "new", "kind": "view", "id": "Mine", "text": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::Conflict);
}

/// A host as `host()` makes it, with a Synapse package named by `SYNAPSE_CONTENT_ROOT`.
async fn host_with_package() -> (TempDir, std::path::PathBuf, std::path::PathBuf, Host) {
    let dir = tempdir().unwrap();
    let vault = dir.path().join("vault");
    let content = dir.path().join("package");
    fs::create_dir_all(&vault).unwrap();
    for folder in ["skills", "harness", "views", "reports"] {
        fs::create_dir_all(content.join(folder)).unwrap();
    }
    let content_text = content.to_string_lossy().to_string();
    let host = Host::new(
        environment(dir.path(), &[("SYNAPSE_CONTENT_ROOT", &content_text)]),
        &dir.path().join("config.json"),
    )
    .await;
    *host.result.lock().unwrap() = CliResult {
        code: 0,
        stdout: json!({ "settings": [{ "key": "SYNAPSE_VAULT_DIR", "value": vault }] }).to_string(),
        stderr: String::new(),
    };
    (dir, vault, content, host)
}

#[tokio::test]
async fn the_vaults_and_the_shipped_views_and_reports_can_be_read() {
    let (_dir, vault, content, mut host) = host_with_package().await;
    fs::write(content.join("views/Shipped.synapse"), "View Shipped").unwrap();
    fs::write(content.join("reports/Status.synapse"), "Report Status").unwrap();
    for (kind, id, text) in [
        ("view", "Mine", "View Mine"),
        ("report", "Daily", "Report Daily"),
    ] {
        host.ask(
            "view.write",
            json!({ "mode": "new", "kind": kind, "id": id, "text": text }),
        )
        .await
        .unwrap();
    }
    for (path, text) in [
        (
            vault.join(".synapse").join("views").join("Mine.synapse"),
            "View Mine",
        ),
        (
            vault.join(".synapse").join("reports").join("Daily.synapse"),
            "Report Daily",
        ),
        (content.join("views/Shipped.synapse"), "View Shipped"),
        (content.join("reports/Status.synapse"), "Report Status"),
    ] {
        let read = host.ask("fs.read", path_of(&path)).await.unwrap();
        assert_eq!(read, json!({ "text": text }), "{}", path.display());
    }
    let listed = host
        .ask("fs.list", path_of(&vault.join(".synapse").join("views")))
        .await
        .unwrap();
    let names: Vec<&str> = listed["entries"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["Mine.synapse"]);
}

#[tokio::test]
async fn nothing_else_of_the_vault_or_the_package_can_be_read() {
    let (_dir, vault, content, mut host) = host_with_package().await;
    fs::write(vault.join("Index.md"), "private").unwrap();
    fs::create_dir_all(vault.join(".synapse").join("schema")).unwrap();
    fs::write(vault.join(".synapse").join("schema").join("x.json"), "{}").unwrap();
    fs::write(content.join("skills/SKILL.md"), "skill").unwrap();
    // A link in the views folder that leads out of it.
    fs::create_dir_all(vault.join(".synapse").join("views")).unwrap();
    #[cfg(unix)]
    std::os::unix::fs::symlink(
        vault.join("Index.md"),
        vault.join(".synapse").join("views").join("Out.synapse"),
    )
    .unwrap();
    let mut refused = vec![
        vault.join("Index.md"),
        vault.join(".synapse").join("schema").join("x.json"),
        content.join("skills/SKILL.md"),
    ];
    if cfg!(unix) {
        refused.push(vault.join(".synapse").join("views").join("Out.synapse"));
    }
    for path in refused {
        let error = host.ask("fs.read", path_of(&path)).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Forbidden, "{}", path.display());
    }
    let error = host.ask("fs.list", path_of(&vault)).await.unwrap_err();
    assert_eq!(error.0, ErrorCode::Forbidden);
}
