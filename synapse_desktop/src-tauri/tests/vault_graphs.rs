//! The folder of a vault. The same cases as the Node host's `vault.test.ts`.

// Some cases name Unix paths; what only they use is unused on Windows.
#![cfg_attr(windows, allow(unused_imports, dead_code))]

mod support;

use serde_json::json;
use std::fs;
use std::path::{Path, PathBuf};
use support::{environment, Host};
use synapse_desktop_host::protocol::ErrorCode;
use synapse_desktop_host::vault::{inspect_vault, seed_vault};
use tempfile::tempdir;

fn s(path: &Path) -> String {
    path.to_string_lossy().to_string()
}

fn note(root: &Path, path: &str) {
    let file = root.join(path);
    fs::create_dir_all(file.parent().unwrap()).unwrap();
    fs::write(file, "# note\n").unwrap();
}

// ---------------------------------------------------------------------------------------------
// The folder of a vault
// ---------------------------------------------------------------------------------------------

#[test]
fn a_folder_that_is_not_there_and_a_file_are_not_a_vault() {
    let dir = tempdir().unwrap();
    let nowhere = inspect_vault(&s(&dir.path().join("nowhere")));
    assert!(
        !nowhere.exists
            && !nowhere.has_index
            && !nowhere.is_git
            && nowhere.notes == 0
            && !nowhere.capped
    );
    note(dir.path(), "plain.md");
    assert!(!inspect_vault(&s(&dir.path().join("plain.md"))).exists);
}

#[test]
fn the_notes_of_a_vault_are_counted_in_every_folder_and_its_index_and_git_are_found() {
    let dir = tempdir().unwrap();
    for path in [
        "Index.md",
        "designs/a.md",
        "designs/deep/b.md",
        "readme.txt",
    ] {
        note(dir.path(), path);
    }
    fs::create_dir(dir.path().join(".git")).unwrap();
    let info = inspect_vault(&s(dir.path()));
    assert!(info.exists && info.has_index && info.is_git && !info.capped);
    assert_eq!(info.notes, 3);
    assert_eq!(info.path, s(dir.path()));
}

#[test]
fn the_folders_that_start_with_a_dot_hold_no_notes_and_a_folder_without_index_or_git_has_none() {
    let dir = tempdir().unwrap();
    note(dir.path(), "a.md");
    note(dir.path(), ".obsidian/workspace.md");
    note(dir.path(), ".git/notes.md");
    let info = inspect_vault(&s(dir.path()));
    assert_eq!(info.notes, 1);
    assert!(info.exists && !info.has_index);
    fs::remove_dir_all(dir.path().join(".git")).unwrap();
    assert!(!inspect_vault(&s(dir.path())).is_git);
}

#[test]
fn a_walk_stops_after_so_many_entries() {
    let dir = tempdir().unwrap();
    for i in 0..20_001 {
        fs::write(dir.path().join(format!("{i}.md")), "x").unwrap();
    }
    let info = inspect_vault(&s(dir.path()));
    assert!(info.capped);
    assert!(info.notes <= 20_000);
}

fn template(dir: &Path) -> PathBuf {
    let path = dir.join("Index.md.template");
    fs::write(&path, "# Index\nthe template\n").unwrap();
    path
}

#[test]
fn a_folder_is_made_a_vault_with_an_index_from_the_template_where_there_is_nothing() {
    let dir = tempdir().unwrap();
    let t = template(dir.path());
    let vault = dir.path().join("a/deeper/vault");
    seed_vault(&s(&vault), Some(&t)).unwrap();
    assert_eq!(
        fs::read_to_string(vault.join("Index.md")).unwrap(),
        "# Index\nthe template\n"
    );
    assert!(inspect_vault(&s(&vault)).has_index);
}

#[test]
fn the_index_is_added_to_a_folder_that_has_notes_which_are_left_as_they_are() {
    let dir = tempdir().unwrap();
    let t = template(dir.path());
    note(dir.path(), "notes/one.md");
    seed_vault(&s(&dir.path().join("notes")), Some(&t)).unwrap();
    assert_eq!(
        fs::read_to_string(dir.path().join("notes/one.md")).unwrap(),
        "# note\n"
    );
    assert!(dir.path().join("notes/Index.md").is_file());
}

#[test]
fn the_index_of_a_vault_that_has_one_is_left_even_when_the_template_is_not_there() {
    let dir = tempdir().unwrap();
    fs::create_dir_all(dir.path().join("v")).unwrap();
    fs::write(dir.path().join("v/Index.md"), "mine\n").unwrap();
    seed_vault(&s(&dir.path().join("v")), None).unwrap();
    assert_eq!(
        fs::read_to_string(dir.path().join("v/Index.md")).unwrap(),
        "mine\n"
    );
    let t = template(dir.path());
    seed_vault(&s(&dir.path().join("v")), Some(&t)).unwrap();
    assert_eq!(
        fs::read_to_string(dir.path().join("v/Index.md")).unwrap(),
        "mine\n"
    );
}

#[test]
fn nothing_is_made_when_what_it_is_made_from_is_not_there_and_a_file_is_not_a_folder() {
    let dir = tempdir().unwrap();
    let vault = dir.path().join("new/vault");
    let error = seed_vault(&s(&vault), None).unwrap_err();
    assert_eq!(error.code, ErrorCode::Conflict);
    assert!(error.message.contains("template"));
    assert!(!vault.exists());
    let missing = dir.path().join("missing.template");
    assert!(seed_vault(&s(&vault), Some(&missing)).is_err());
    note(dir.path(), "plain.md");
    let t = template(dir.path());
    let error = seed_vault(&s(&dir.path().join("plain.md")), Some(&t)).unwrap_err();
    assert!(error.message.contains("is not a folder"));
}

#[tokio::test]
async fn through_the_host_a_path_must_be_absolute_and_a_tilde_is_the_home_folder() {
    let dir = tempdir().unwrap();
    note(dir.path(), "vault/a.md");
    let mut host = Host::new(
        environment(
            dir.path(),
            &[("XDG_CONFIG_HOME", &s(&dir.path().join("xdg")))],
        ),
        &dir.path().join("config.json"),
    )
    .await;
    let relative = host
        .ask("vault.inspect", json!({ "path": "relative/dir" }))
        .await
        .unwrap_err();
    assert_eq!(relative.0, ErrorCode::BadRequest);
    let empty = host
        .ask("vault.inspect", json!({ "path": "" }))
        .await
        .unwrap_err();
    assert_eq!(empty.0, ErrorCode::BadRequest);
    let absolute = host
        .ask(
            "vault.inspect",
            json!({ "path": s(&dir.path().join("vault")) }),
        )
        .await
        .unwrap();
    assert_eq!(
        (absolute["exists"].clone(), absolute["notes"].clone()),
        (json!(true), json!(1))
    );
    let tilde = host
        .ask("vault.inspect", json!({ "path": "~/vault" }))
        .await
        .unwrap();
    assert_eq!(tilde["path"], json!(s(&dir.path().join("vault"))));
    assert_eq!(tilde["notes"], json!(1));
    let home = host
        .ask("vault.inspect", json!({ "path": "~" }))
        .await
        .unwrap();
    assert_eq!(home["path"], json!(s(dir.path())));
}

#[tokio::test]
async fn seeding_through_the_host_uses_the_template_of_the_content_the_program_is_in() {
    let dir = tempdir().unwrap();
    // A package with the template, found by SYNAPSE_CONTENT_ROOT.
    let pkg = dir.path().join("pkg");
    fs::create_dir_all(pkg.join("skills")).unwrap();
    fs::create_dir_all(pkg.join("harness")).unwrap();
    fs::write(pkg.join("Index.md.template"), "# Index\nthe template\n").unwrap();
    let mut host = Host::new(
        environment(
            dir.path(),
            &[
                ("XDG_CONFIG_HOME", &s(&dir.path().join("xdg"))),
                ("SYNAPSE_CONTENT_ROOT", &s(&pkg)),
            ],
        ),
        &dir.path().join("config.json"),
    )
    .await;
    let target = dir.path().join("new-vault");
    let seeded = host
        .ask("vault.seed", json!({ "path": s(&target) }))
        .await
        .unwrap();
    assert_eq!(
        (seeded["exists"].clone(), seeded["hasIndex"].clone()),
        (json!(true), json!(true))
    );
    assert_eq!(
        fs::read_to_string(target.join("Index.md")).unwrap(),
        "# Index\nthe template\n"
    );

    let mut without = Host::new(
        environment(
            dir.path(),
            &[("XDG_CONFIG_HOME", &s(&dir.path().join("xdg")))],
        ),
        &dir.path().join("config2.json"),
    )
    .await;
    let refused = without
        .ask(
            "vault.seed",
            json!({ "path": s(&dir.path().join("other")) }),
        )
        .await
        .unwrap_err();
    assert_eq!(refused.0, ErrorCode::Conflict);
}

// ---------------------------------------------------------------------------------------------
// One image of the vault. The same cases as the Node host's `vault-image.test.ts`.
// ---------------------------------------------------------------------------------------------

/// A host over a fake bytes runner, in a folder of its own.
async fn image_host(dir: &Path) -> Host {
    Host::new(
        environment(dir, &[("XDG_CONFIG_HOME", &s(&dir.join("xdg")))]),
        &dir.join("config.json"),
    )
    .await
}

/// The first bytes of a PNG file.
const PNG: &[u8] = &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0xff];

#[tokio::test]
async fn vault_image_hands_back_the_bytes_of_a_png_as_base64() {
    let dir = tempdir().unwrap();
    let mut host = image_host(dir.path()).await;
    host.bytes_result.lock().unwrap().stdout = PNG.to_vec();
    let image = host
        .ask("vault.image", json!({ "path": "assets/a.png" }))
        .await
        .unwrap();
    assert_eq!(
        image,
        json!({ "mime": "image/png", "base64": "iVBORw0KGgoA/w==" })
    );
    let calls = host.bytes_calls.lock().unwrap();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].args, ["vault-read", "assets/a.png"]);
}

#[tokio::test]
async fn vault_image_refuses_a_path_out_of_the_vault_or_not_an_image_without_running() {
    let dir = tempdir().unwrap();
    let mut host = image_host(dir.path()).await;
    for path in ["../a.png", "/a.png", "a\\b.png", "a.svg"] {
        let refused = host
            .ask("vault.image", json!({ "path": path }))
            .await
            .unwrap_err();
        assert_eq!(refused.0, ErrorCode::BadRequest, "{path}");
    }
    assert!(host.bytes_calls.lock().unwrap().is_empty());
}

#[tokio::test]
async fn vault_image_past_the_cap_is_too_large() {
    let dir = tempdir().unwrap();
    let mut host = image_host(dir.path()).await;
    {
        let mut said = host.bytes_result.lock().unwrap();
        said.code = -1;
        said.too_large = true;
    }
    let refused = host
        .ask("vault.image", json!({ "path": "assets/big.jpg" }))
        .await
        .unwrap_err();
    assert_eq!(refused.0, ErrorCode::TooLarge);
}

#[tokio::test]
async fn vault_image_that_cannot_be_read_is_not_found_with_what_the_program_said() {
    let dir = tempdir().unwrap();
    let mut host = image_host(dir.path()).await;
    {
        let mut said = host.bytes_result.lock().unwrap();
        said.code = 1;
        said.stderr = "no such note: assets/gone.png\n".into();
    }
    let refused = host
        .ask("vault.image", json!({ "path": "assets/gone.png" }))
        .await
        .unwrap_err();
    assert_eq!(
        refused,
        (ErrorCode::NotFound, "no such note: assets/gone.png".into())
    );
}
