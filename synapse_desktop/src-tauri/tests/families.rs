//! The first families of requests, asked through a connection as the page asks them: files, settings,
//! the programs of Synapse, the projects and conventions, and what the host says of the machine. The
//! same cases as the Node host's `calls.test.ts` and `config-store.test.ts`.

mod support;

use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use support::{environment, Host};
use synapse_desktop_host::protocol::ErrorCode;
use tempfile::{tempdir, TempDir};

struct World {
    dir: TempDir,
}

impl World {
    fn new() -> World {
        World {
            dir: tempdir().unwrap(),
        }
    }

    fn path(&self, rest: &str) -> String {
        // Component by component: the host builds its paths that way, and on Windows a path with
        // both separators is another string.
        let mut path = self.dir.path().to_path_buf();
        for part in rest.split('/') {
            path.push(part);
        }
        path.to_string_lossy().to_string()
    }

    /// A host in this world: the home is the folder, the configuration directory is under it.
    async fn host(&self, vars: &[(&str, &str)]) -> Host {
        let mut all: Vec<(&str, String)> = vec![("XDG_CONFIG_HOME", self.path("xdg"))];
        all.extend(vars.iter().map(|(k, v)| (*k, v.to_string())));
        let refs: Vec<(&str, &str)> = all.iter().map(|(k, v)| (*k, v.as_str())).collect();
        Host::new(
            environment(self.dir.path(), &refs),
            &self.dir.path().join("config.json"),
        )
        .await
    }
}

fn code(error: (ErrorCode, String)) -> ErrorCode {
    error.0
}

/// The cards over the shipped views that took the place of the Vault card, as the host stores them.
fn vault_view_cards() -> Value {
    let card = |id: &str, view: &str, title: &str, subtitle: &str| {
        json!({
            "id": id,
            "vaultView": view,
            "title": title,
            "input": null,
            "view": { "layout": "list", "items": "rows", "title": "frontmatter.title", "subtitle": subtitle },
        })
    };
    let mut open = card(
        "tasks-open",
        "Tasks_Open",
        "In progress",
        "frontmatter.task_id",
    );
    open["view"]["badge"] = json!("frontmatter.status");
    json!([
        card(
            "designs-discussing",
            "Designs_Discussing",
            "Discussing",
            "frontmatter.note_id"
        ),
        card(
            "ready-without-task",
            "Ready_Without_Task",
            "Ready, not yet compiled",
            "frontmatter.note_id"
        ),
        card(
            "open-questions",
            "Ready_With_Open_Questions",
            "Open questions",
            "frontmatter.note_id"
        ),
        open,
        card(
            "tasks-in-review",
            "Tasks_In_Review",
            "Awaiting review",
            "frontmatter.task_id"
        ),
    ])
}

/// The one card of a new config, as both hosts write it.
fn status_card() -> Value {
    json!({
        "id": "status",
        "vaultReport": "Status",
        "title": "Status",
        "input": null,
        "view": {
            "layout": "list",
            "items": "rows",
            "title": "frontmatter.title",
            "subtitle": "frontmatter.note_id",
            "badge": "frontmatter.status",
            "group": "section",
        },
    })
}

/// Their ids, in their order.
const VAULT_VIEW_IDS: [&str; 5] = [
    "designs-discussing",
    "ready-without-task",
    "open-questions",
    "tasks-open",
    "tasks-in-review",
];

#[tokio::test]
async fn config_get_answers_the_default_configuration_and_the_paths() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let answer = host.ask("config.get", json!({})).await.unwrap();
    assert_eq!(
        answer["config"],
        json!({
            // Nothing names a work directory, so it is the default in the home.
            "workDir": world.path(".cache/synapse/work"),
            "definitionPaths": [],
            "defaultHarness": null,
            "defaultModels": {},
            "defaultEfforts": {},
            "env": {},
            "recentVaults": [],
            "terminalFolder": null,
            "homeCards": [status_card()],
            "homeLayout": { "wide": ["status"], "left": [], "right": [] },
            "homeColumns": "left-wider",
            "homeRefreshHours": 2,
            "appFont": null,
            "terminalFont": null,
            "appFontSize": 18,
            "terminalFontSize": 15,
            "fontScale": 100,
            "notifyWhenWaiting": true,
            "brainGlow": true,
        })
    );
}

#[tokio::test]
async fn config_set_keeps_what_it_stores_and_what_another_setting_changes_leaves_alone() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    host.ask(
        "config.set",
        json!({ "patch": { "env": { "SYNAPSE_X": "1" } } }),
    )
    .await
    .unwrap();
    host.ask(
        "config.set",
        json!({ "patch": { "workDir": "/w", "defaultHarness": "Codex" } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(
        config,
        json!({
            "workDir": "/w",
            "definitionPaths": [],
            "defaultHarness": "Codex",
            "defaultModels": {},
            "defaultEfforts": {},
            "env": { "SYNAPSE_X": "1" },
            "recentVaults": [],
            "terminalFolder": null,
            "homeCards": [status_card()],
            "homeLayout": { "wide": ["status"], "left": [], "right": [] },
            "homeColumns": "left-wider",
            "homeRefreshHours": 2,
            "appFont": null,
            "terminalFont": null,
            "appFontSize": 18,
            "terminalFontSize": 15,
            "fontScale": 100,
            "notifyWhenWaiting": true,
            "brainGlow": true,
        })
    );
    // A setting set to null is set, and one left out is left.
    host.ask("config.set", json!({ "patch": { "defaultHarness": null } }))
        .await
        .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["defaultHarness"], Value::Null);
    assert_eq!(config["workDir"], "/w");
}

#[tokio::test]
async fn a_stored_config_with_the_old_code_graph_settings_loads_without_them() {
    let world = World::new();
    // Written before the code graph went: its repositories and its Home card.
    fs::write(
        world.path("config.json"),
        json!({
            "workDir": "/w",
            "definitionPaths": [],
            "defaultHarness": null,
            "graphRepos": { "a@main": "/code/a" },
            "homeLayout": {
                "left": ["needs-attention", "continue"],
                "right": ["vault", "pipelines", "code-graph"],
            },
        })
        .to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["workDir"], "/w");
    assert!(config.get("graphRepos").is_none());
    // The Vault card it had gave its place to the cards over the shipped views.
    assert_eq!(
        config["homeLayout"],
        json!({ "wide": [], "left": VAULT_VIEW_IDS[..3], "right": VAULT_VIEW_IDS[3..] })
    );
}

#[tokio::test]
async fn config_set_keeps_home_cards_and_the_refresh_interval() {
    let world = World::new();
    // A file written before the cards existed reads as the cards over the shipped views, which took
    // the Vault card's place, and two hours.
    fs::write(
        world.path("config.json"),
        json!({ "workDir": "/w", "definitionPaths": [], "defaultHarness": null }).to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeCards"], vault_view_cards());
    assert_eq!(config["homeRefreshHours"], 2);

    let cards = json!([
        {
            "id": "open-prs",
            "pipeline": "Open_Prs",
            "title": "Open PRs",
            "input": null,
            "view": {
                "layout": "list",
                "items": "prs",
                "title": "title",
                "link": "url",
                "tone": "build_tone",
                "link2": "build_url",
                "link2Label": "Build",
                "details": "last_comment",
                "detailsLabel": "Last comment",
                "group": "kind",
            },
        },
        {
            "id": "vault_counts-2",
            "pipeline": "Vault_Counts",
            "title": "Vault",
            "input": { "repo": "synapse" },
            "view": {
                "layout": "tiles",
                "tiles": [{ "field": "notes", "label": "Notes", "tone": "notes_tone" }],
            },
        },
    ]);
    host.ask(
        "config.set",
        json!({ "patch": { "homeCards": cards, "homeRefreshHours": 5 } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeCards"], cards);
    assert_eq!(config["homeRefreshHours"], 5);
    assert_eq!(config["workDir"], "/w");
}

#[tokio::test]
async fn config_set_keeps_a_home_layout_with_ids_it_does_not_know() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    // An id no card has, as a newer version may write, is kept.
    let layout = json!({
        "wide": ["status"],
        "left": ["tasks-open", "from-a-newer-version"],
        "right": ["an-old-card"],
    });
    host.ask("config.set", json!({ "patch": { "homeLayout": layout } }))
        .await
        .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeLayout"], layout);
}

#[tokio::test]
async fn config_set_refuses_a_bad_home_layout() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let many: Vec<String> = (0..65).map(|n| format!("card-{n}")).collect();
    let cases = [
        (
            json!({ "homeLayout": { "left": ["vault"], "right": ["vault"] } }),
            "a card shows once in homeLayout",
        ),
        (
            json!({ "homeLayout": { "wide": ["other"], "left": ["other"], "right": [] } }),
            "a card shows once in homeLayout",
        ),
        (
            json!({ "homeLayout": { "left": many, "right": [] } }),
            "homeLayout holds at most 64 cards",
        ),
        (
            json!({ "homeLayout": { "wide": many[..22], "left": many[22..44], "right": many[44..] } }),
            "homeLayout holds at most 64 cards",
        ),
        (
            json!({ "homeLayout": { "left": ["no/slash"], "right": [] } }),
            "a card id is 1 to 64 letters, digits, - or _",
        ),
    ];
    for (patch, message) in cases {
        let error = host
            .ask("config.set", json!({ "patch": patch }))
            .await
            .unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{message}");
        assert!(error.1.contains(message), "{} lacks {message}", error.1);
    }
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(
        config["homeLayout"],
        json!({ "wide": ["status"], "left": [], "right": [] })
    );
}

/// The layout a host reads from a file with these cards and this layout.
async fn stored_layout(cards: Value, layout: Value) -> Value {
    let world = World::new();
    fs::write(
        world.path("config.json"),
        json!({
            "workDir": "/w",
            "definitionPaths": [],
            "defaultHarness": null,
            "homeCards": cards,
            "homeLayout": layout,
        })
        .to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    host.ask("config.get", json!({})).await.unwrap()["config"]["homeLayout"].clone()
}

#[tokio::test]
async fn config_get_reads_a_layout_without_a_wide_section() {
    let layout = json!({ "left": ["status"], "right": ["other"] });
    assert_eq!(
        stored_layout(json!([status_card()]), layout).await,
        json!({ "wide": [], "left": ["status"], "right": ["other"] })
    );
}

#[tokio::test]
async fn config_get_leaves_out_the_cards_that_are_gone() {
    let layout = json!({
        "wide": ["a", "needs-attention", "b"],
        "left": ["continue", "c", "pipelines"],
        "right": ["d", "code-graph", "e"],
    });
    assert_eq!(
        stored_layout(json!([status_card()]), layout.clone()).await,
        json!({ "wide": ["a", "b"], "left": ["c"], "right": ["d", "e"] })
    );

    // A card of the person's own with such an id keeps its place.
    let mut own = status_card();
    own["id"] = json!("pipelines");
    assert_eq!(
        stored_layout(json!([own]), layout).await,
        json!({ "wide": ["a", "b"], "left": ["c", "pipelines"], "right": ["d", "e"] })
    );
}

#[tokio::test]
async fn config_get_shares_the_cards_when_a_column_only_had_cards_that_are_gone() {
    for (stored, read) in [
        (
            json!({ "left": ["needs-attention", "continue"], "right": ["a", "b", "c", "pipelines"] }),
            json!({ "wide": [], "left": ["a", "b"], "right": ["c"] }),
        ),
        (
            json!({ "left": ["a", "b"], "right": ["pipelines"] }),
            json!({ "wide": [], "left": ["a"], "right": ["b"] }),
        ),
        // A column the person emptied stays empty.
        (
            json!({ "left": [], "right": ["a", "pipelines", "b"] }),
            json!({ "wide": [], "left": [], "right": ["a", "b"] }),
        ),
    ] {
        assert_eq!(stored_layout(json!([status_card()]), stored).await, read);
    }
}

#[tokio::test]
async fn config_get_replaces_the_vault_card_in_the_wide_section_too() {
    let layout = json!({ "wide": ["status", "vault"], "left": [], "right": [] });
    let mut wide = vec!["status"];
    wide.extend(VAULT_VIEW_IDS);
    assert_eq!(
        stored_layout(json!([status_card()]), layout).await,
        json!({ "wide": wide, "left": [], "right": [] })
    );
}

#[tokio::test]
async fn config_set_keeps_the_width_of_the_columns_and_refuses_another_word() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    for columns in ["equal", "left-wider", "right-wider"] {
        host.ask("config.set", json!({ "patch": { "homeColumns": columns } }))
            .await
            .unwrap();
        let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
        assert_eq!(config["homeColumns"], columns);
    }
    let error = host
        .ask("config.set", json!({ "patch": { "homeColumns": "wider" } }))
        .await;
    assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest);
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeColumns"], "right-wider");
}

#[tokio::test]
async fn a_stored_layout_with_the_vault_card_gets_the_view_cards_in_its_place_once() {
    let world = World::new();
    let mine = json!({
        "id": "open-prs",
        "pipeline": "Open_Prs",
        "title": "Open PRs",
        "input": null,
        "view": { "layout": "text" },
    });
    fs::write(
        world.path("config.json"),
        json!({
            "workDir": "/w",
            "definitionPaths": [],
            "defaultHarness": null,
            "homeCards": [mine],
            "homeLayout": { "left": ["vault", "other"], "right": ["open-prs"] },
        })
        .to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    let mut left: Vec<&str> = VAULT_VIEW_IDS.to_vec();
    left.push("other");
    assert_eq!(
        config["homeLayout"],
        json!({ "wide": [], "left": left, "right": ["open-prs"] })
    );
    let mut cards = vec![mine.clone()];
    cards.extend(vault_view_cards().as_array().unwrap().iter().cloned());
    assert_eq!(config["homeCards"], json!(cards));

    // Once the person removes a card and the config is saved, it does not come back.
    let fewer: Vec<Value> = cards
        .into_iter()
        .filter(|card| card["id"] != "tasks-open")
        .collect();
    let layout = json!({
        "wide": [],
        "left": ["ready-without-task", "open-questions", "tasks-in-review", "other"],
        "right": ["open-prs"],
    });
    host.ask(
        "config.set",
        json!({ "patch": { "homeCards": fewer, "homeLayout": layout } }),
    )
    .await
    .unwrap();
    let mut again = world.host(&[]).await;
    let config = again.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeCards"], json!(fewer));
    assert_eq!(config["homeLayout"], layout);
}

#[tokio::test]
async fn a_card_of_its_own_with_the_id_vault_keeps_its_place_and_no_card_is_added_twice() {
    let world = World::new();
    let own = json!({
        "id": "vault",
        "pipeline": "Vault_Counts",
        "title": "Vault",
        "input": null,
        "view": { "layout": "text" },
    });
    let write = |cards: Value, layout: Value| {
        fs::write(
            world.path("config.json"),
            json!({
                "workDir": "/w",
                "definitionPaths": [],
                "defaultHarness": null,
                "homeCards": cards,
                "homeLayout": layout,
            })
            .to_string(),
        )
        .unwrap();
    };
    write(json!([own]), json!({ "left": ["vault"], "right": [] }));
    let config = world
        .host(&[])
        .await
        .ask("config.get", json!({}))
        .await
        .unwrap()["config"]
        .clone();
    assert_eq!(config["homeCards"], json!([own]));
    assert_eq!(
        config["homeLayout"],
        json!({ "wide": [], "left": ["vault"], "right": [] })
    );

    let mut kept = vault_view_cards()[3].clone();
    kept["title"] = json!("My open tasks");
    write(
        json!([kept]),
        json!({ "left": ["tasks-open"], "right": ["vault"] }),
    );
    let config = world
        .host(&[])
        .await
        .ask("config.get", json!({}))
        .await
        .unwrap()["config"]
        .clone();
    assert_eq!(
        config["homeLayout"],
        json!({
            "wide": [],
            "left": ["tasks-open"],
            "right": ["designs-discussing", "ready-without-task", "open-questions", "tasks-in-review"],
        })
    );
    let titles: Vec<&Value> = config["homeCards"]
        .as_array()
        .unwrap()
        .iter()
        .map(|card| &card["title"])
        .collect();
    assert_eq!(
        titles,
        [
            "My open tasks",
            "Discussing",
            "Ready, not yet compiled",
            "Open questions",
            "Awaiting review"
        ]
    );
}

#[tokio::test]
async fn config_set_keeps_view_and_report_cards_and_refuses_a_card_with_two_sources_or_none() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let view = json!({ "layout": "list", "items": "rows", "title": "frontmatter.title" });
    let card = json!({ "id": "tasks-open", "vaultView": "Tasks_Open", "title": "Open tasks", "view": view });
    let grouped = json!({ "layout": "list", "items": "rows", "title": "frontmatter.title", "group": "section" });
    let report =
        json!({ "id": "status", "vaultReport": "Status", "title": "Status", "view": grouped });
    host.ask(
        "config.set",
        json!({ "patch": { "homeCards": [card, report] } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    let saved = &config["homeCards"][0];
    assert_eq!(saved["vaultView"], "Tasks_Open");
    assert_eq!(saved["view"], view);
    assert!(saved.get("pipeline").is_none(), "{saved}");
    let saved_report = &config["homeCards"][1];
    assert_eq!(saved_report["vaultReport"], "Status");
    assert_eq!(saved_report["view"], grouped);
    assert!(saved_report.get("pipeline").is_none(), "{saved_report}");
    assert!(saved_report.get("vaultView").is_none(), "{saved_report}");
    let cases = [
        (
            json!({ "id": "c", "pipeline": "Open_Prs", "vaultView": "Tasks_Open", "title": "C", "input": null, "view": view }),
            "a card shows one of a pipeline, a view or a report",
        ),
        (
            json!({ "id": "c", "vaultView": "Tasks_Open", "vaultReport": "Status", "title": "C", "view": view }),
            "a card shows one of a pipeline, a view or a report",
        ),
        (
            json!({ "id": "c", "title": "C", "input": null, "view": view }),
            "a card names its pipeline, its view or its report",
        ),
        (
            json!({ "id": "c", "vaultView": "../Tasks_Open", "title": "C", "view": view }),
            "a card names its view by its id",
        ),
        (
            json!({ "id": "c", "vaultReport": "../Status", "title": "C", "view": view }),
            "a card names its report by its id",
        ),
    ];
    for (card, message) in cases {
        let error = host
            .ask("config.set", json!({ "patch": { "homeCards": [card] } }))
            .await
            .unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{message}");
        assert!(error.1.contains(message), "{} lacks {message}", error.1);
    }
}

#[tokio::test]
async fn config_set_refuses_a_second_link_or_details_without_a_label_and_an_empty_tone() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let card = |view: Value| {
        json!({
            "id": "open-prs",
            "pipeline": "Open_Prs",
            "title": "Open PRs",
            "input": null,
            "view": view,
        })
    };
    let list = |extra: Value| {
        let mut view = json!({ "layout": "list", "items": "prs", "title": "title" });
        view.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        view
    };
    let cases = [
        (
            list(json!({ "link2": "build_url" })),
            "a second link needs a label of 1 to 40 characters",
        ),
        (
            list(json!({ "link2": "build_url", "link2Label": "x".repeat(41) })),
            "a second link needs a label of 1 to 40 characters",
        ),
        (
            list(json!({ "details": "last_comment" })),
            "details needs a label of 1 to 40 characters",
        ),
        (
            list(json!({ "details": "last_comment", "detailsLabel": "x".repeat(41) })),
            "details needs a label of 1 to 40 characters",
        ),
        (
            list(json!({ "details": "", "detailsLabel": "Last comment" })),
            "a field name must not be empty",
        ),
        (
            list(json!({ "tone": "" })),
            "a field name must not be empty",
        ),
        (
            json!({ "layout": "tiles", "tiles": [{ "field": "notes", "label": "Notes", "tone": "" }] }),
            "a field name must not be empty",
        ),
    ];
    for (view, message) in cases {
        let error = host
            .ask(
                "config.set",
                json!({ "patch": { "homeCards": [card(view.clone())] } }),
            )
            .await
            .unwrap_err();
        assert!(error.1.contains(message), "{view}: {}", error.1);
        assert_eq!(code(error), ErrorCode::BadRequest, "{view}");
    }
}

#[tokio::test]
async fn config_set_refuses_a_bad_card_id_and_an_interval_of_zero() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let card = |id: &str| {
        json!({
            "id": id,
            "pipeline": "Open_Prs",
            "title": "Open PRs",
            "input": null,
            "view": { "layout": "text" },
        })
    };
    let long = "x".repeat(65);
    for id in ["", "../x", "a/b", "a.b", long.as_str()] {
        let error = host
            .ask(
                "config.set",
                json!({ "patch": { "homeCards": [card(id)] } }),
            )
            .await;
        assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest, "{id:?}");
    }
    let error = host
        .ask(
            "config.set",
            json!({ "patch": { "homeCards": [card("../x")] } }),
        )
        .await;
    assert!(error
        .unwrap_err()
        .1
        .contains("a card id is 1 to 64 letters, digits, - or _"),);
    for hours in [json!(0), json!(169), json!(1.5)] {
        let error = host
            .ask(
                "config.set",
                json!({ "patch": { "homeRefreshHours": hours } }),
            )
            .await;
        assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest, "{hours}");
    }
    let error = host
        .ask("config.set", json!({ "patch": { "homeRefreshHours": 0 } }))
        .await;
    assert!(error
        .unwrap_err()
        .1
        .contains("homeRefreshHours is a whole number from 1 to 168"));
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["homeCards"], json!([status_card()]));
    assert_eq!(config["homeRefreshHours"], 2);
}

#[tokio::test]
async fn config_set_saves_and_clears_the_fonts_and_saves_the_sizes_and_the_scale() {
    let world = World::new();
    // A file written before the fonts existed reads as no fonts and the default sizes.
    fs::write(
        world.path("config.json"),
        json!({ "workDir": "/w", "definitionPaths": [], "defaultHarness": null }).to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["appFont"], Value::Null);
    assert_eq!(config["terminalFont"], Value::Null);
    assert_eq!(config["appFontSize"], 18);
    assert_eq!(config["terminalFontSize"], 15);
    assert_eq!(config["fontScale"], 100);

    host.ask(
        "config.set",
        json!({ "patch": {
            "appFont": "\"Fira Code\", Menlo",
            "terminalFont": "Menlo",
            "appFontSize": 10,
            "terminalFontSize": 40,
            "fontScale": 300,
        } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["appFont"], "\"Fira Code\", Menlo");
    assert_eq!(config["terminalFont"], "Menlo");
    assert_eq!(config["appFontSize"], 10);
    assert_eq!(config["terminalFontSize"], 40);
    assert_eq!(config["fontScale"], 300);

    // The other ends of the ranges; one font cleared, the other left.
    host.ask(
        "config.set",
        json!({ "patch": {
            "appFont": null,
            "appFontSize": 32,
            "terminalFontSize": 8,
            "fontScale": 50,
        } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["appFont"], Value::Null);
    assert_eq!(config["terminalFont"], "Menlo");
    assert_eq!(config["appFontSize"], 32);
    assert_eq!(config["terminalFontSize"], 8);
    assert_eq!(config["fontScale"], 50);
}

#[tokio::test]
async fn config_notifies_when_a_run_waits_unless_turned_off_and_keeps_it_off() {
    let world = World::new();
    std::fs::write(
        world.path("config.json"),
        json!({ "workDir": "/w", "definitionPaths": [], "defaultHarness": null }).to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["notifyWhenWaiting"], true);

    host.ask(
        "config.set",
        json!({ "patch": { "notifyWhenWaiting": false } }),
    )
    .await
    .unwrap();
    host.ask("config.set", json!({ "patch": { "appFontSize": 20 } }))
        .await
        .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["notifyWhenWaiting"], false);
}

#[tokio::test]
async fn config_lets_the_brain_glow_unless_turned_off_and_keeps_it_off() {
    let world = World::new();
    std::fs::write(
        world.path("config.json"),
        json!({ "workDir": "/w", "definitionPaths": [], "defaultHarness": null }).to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["brainGlow"], true);

    host.ask("config.set", json!({ "patch": { "brainGlow": false } }))
        .await
        .unwrap();
    host.ask("config.set", json!({ "patch": { "appFontSize": 20 } }))
        .await
        .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["brainGlow"], false);
}

#[tokio::test]
async fn config_set_refuses_a_bad_font_size_or_scale_and_changes_nothing() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let font_message =
        "a font is a CSS font list of 1 to 200 characters, without ; { } < > ( ) or a backslash";
    let long = "a".repeat(201);
    let mut bad: Vec<(&str, Value, &str)> = vec![];
    for font in [
        "",
        "a;b",
        "a{b",
        "a}b",
        "a<b",
        "a>b",
        "a(b",
        "a)b",
        "a\\b",
        "a\nb",
        "a\u{7f}b",
        long.as_str(),
    ] {
        bad.push(("appFont", json!(font), font_message));
        bad.push(("terminalFont", json!(font), font_message));
    }
    for (key, value, message) in [
        (
            "appFontSize",
            json!(9),
            "appFontSize is a whole number from 10 to 32",
        ),
        (
            "appFontSize",
            json!(33),
            "appFontSize is a whole number from 10 to 32",
        ),
        ("appFontSize", json!(18.5), ""),
        (
            "terminalFontSize",
            json!(7),
            "terminalFontSize is a whole number from 8 to 40",
        ),
        (
            "terminalFontSize",
            json!(41),
            "terminalFontSize is a whole number from 8 to 40",
        ),
        ("terminalFontSize", json!(15.5), ""),
        (
            "fontScale",
            json!(49),
            "fontScale is a whole number from 50 to 300",
        ),
        (
            "fontScale",
            json!(301),
            "fontScale is a whole number from 50 to 300",
        ),
        ("fontScale", json!(100.5), ""),
    ] {
        bad.push((key, value, message));
    }
    for (key, value, message) in bad {
        let error = host
            .ask("config.set", json!({ "patch": { key: value.clone() } }))
            .await
            .unwrap_err();
        assert_eq!(code(error.clone()), ErrorCode::BadRequest, "{key} {value}");
        assert!(error.1.contains(message), "{key} {value}: {}", error.1);
    }
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["appFont"], Value::Null);
    assert_eq!(config["terminalFont"], Value::Null);
    assert_eq!(config["appFontSize"], 18);
    assert_eq!(config["terminalFontSize"], 15);
    assert_eq!(config["fontScale"], 100);
}

#[tokio::test]
async fn config_set_counts_a_card_title_in_utf16_units_as_the_node_host_does() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let card = |title: String| {
        json!({
            "id": "c1",
            "pipeline": "Open_Prs",
            "title": title,
            "input": null,
            "view": { "layout": "text" },
        })
    };
    // 101 emoji are 101 chars but 202 UTF-16 units: over the limit of 200.
    let error = host
        .ask(
            "config.set",
            json!({ "patch": { "homeCards": [card("\u{1F600}".repeat(101))] } }),
        )
        .await;
    assert!(error
        .unwrap_err()
        .1
        .contains("a card title is 1 to 200 characters"));
    host.ask(
        "config.set",
        json!({ "patch": { "homeCards": [card("\u{1F600}".repeat(100))] } }),
    )
    .await
    .unwrap();
}

#[tokio::test]
async fn home_folder_makes_the_card_folder_under_the_work_dir() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let answer = host
        .ask("home.folder", json!({ "card": "card-1" }))
        .await
        .unwrap();
    let folder = world.path(".cache/synapse/work/home/card-1");
    let records = world.path(".cache/synapse/work/home-records/card-1");
    assert_eq!(answer, json!({ "path": folder, "records": records }));
    assert!(Path::new(&folder).is_dir());
    assert!(Path::new(&records).is_dir());

    // An existing folder is answered as it is, with what it holds.
    fs::write(Path::new(&folder).join("kept.txt"), "kept").unwrap();
    let again = host
        .ask("home.folder", json!({ "card": "card-1" }))
        .await
        .unwrap();
    assert_eq!(again, json!({ "path": folder, "records": records }));
    assert_eq!(
        fs::read_to_string(Path::new(&folder).join("kept.txt")).unwrap(),
        "kept"
    );
}

#[tokio::test]
async fn home_folder_refuses_a_card_id_with_a_separator() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    for card in ["../x", "a/b", "a\\b", "a.b", ""] {
        let error = host
            .ask("home.folder", json!({ "card": card }))
            .await
            .unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{card:?}");
        assert!(
            error
                .1
                .contains("a card id is 1 to 64 letters, digits, - or _"),
            "{card:?}: {}",
            error.1
        );
    }
    assert!(!Path::new(&world.path(".cache/synapse/work/home")).exists());
}

#[tokio::test]
async fn the_file_is_written_whole_and_a_file_written_before_a_setting_existed_is_read() {
    let world = World::new();
    fs::write(
        world.path("config.json"),
        json!({ "workDir": "/w", "definitionPaths": [], "defaultHarness": "Codex" }).to_string(),
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["workDir"], "/w");
    assert_eq!(config["env"], json!({}));
    assert_eq!(config["recentVaults"], json!([]));
    assert_eq!(config["terminalFolder"], Value::Null);

    host.ask("config.set", json!({ "patch": { "recentVaults": ["/v"] } }))
        .await
        .unwrap();
    let text = fs::read_to_string(world.path("config.json")).unwrap();
    assert!(text.ends_with("}\n"));
    assert!(text.starts_with("{\n  \"workDir\": \"/w\""), "{text}");
    assert!(!Path::new(&world.path("config.json.tmp")).exists());
}

#[tokio::test]
async fn a_variable_with_a_name_no_shell_takes_too_many_variables_and_nine_vaults_are_refused() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    for name in ["BAD NAME", "1X", "A=B", ""] {
        let error = host
            .ask("config.set", json!({ "patch": { "env": { name: "1" } } }))
            .await;
        assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest, "{name:?}");
    }
    let many: serde_json::Map<String, Value> =
        (0..65).map(|i| (format!("V{i}"), json!("x"))).collect();
    let error = host
        .ask("config.set", json!({ "patch": { "env": many } }))
        .await;
    assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest);
    let nine: Vec<String> = (0..9).map(|i| format!("/v{i}")).collect();
    let error = host
        .ask("config.set", json!({ "patch": { "recentVaults": nine } }))
        .await;
    assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest);
    // A model a command line could take for a flag.
    let error = host
        .ask(
            "config.set",
            json!({ "patch": { "defaultModels": { "Claude": "-m x" } } }),
        )
        .await;
    assert_eq!(code(error.unwrap_err()), ErrorCode::BadRequest);
    host.ask(
        "config.set",
        json!({ "patch": { "defaultModels": { "Claude": "sonnet[1m]" } } }),
    )
    .await
    .unwrap();
}

#[tokio::test]
async fn the_work_directory_is_the_variable_of_the_app_else_of_the_host_else_the_saved_one_else_the_default(
) {
    let world = World::new();
    let work_dir = |config: Value| config["config"]["workDir"].clone();

    let mut plain = world.host(&[]).await;
    assert_eq!(
        work_dir(plain.ask("config.get", json!({})).await.unwrap()),
        json!(world.path(".cache/synapse/work"))
    );

    let mut started = world.host(&[("SYNAPSE_WORK_DIR", "/started")]).await;
    assert_eq!(
        work_dir(started.ask("config.get", json!({})).await.unwrap()),
        json!("/started")
    );

    started
        .ask("config.set", json!({ "patch": { "workDir": "/saved" } }))
        .await
        .unwrap();
    // A saved one does not replace what the host was started with, and another setting leaves it.
    started
        .ask(
            "config.set",
            json!({ "patch": { "defaultHarness": "Codex" } }),
        )
        .await
        .unwrap();
    assert_eq!(
        work_dir(started.ask("config.get", json!({})).await.unwrap()),
        json!("/started")
    );
    let stored: Value =
        serde_json::from_str(&fs::read_to_string(world.path("config.json")).unwrap()).unwrap();
    assert_eq!(stored["workDir"], "/saved");

    let mut saved = world.host(&[]).await;
    assert_eq!(
        work_dir(saved.ask("config.get", json!({})).await.unwrap()),
        json!("/saved")
    );

    saved
        .ask(
            "config.set",
            json!({ "patch": { "env": { "SYNAPSE_WORK_DIR": "/app" } } }),
        )
        .await
        .unwrap();
    let mut both = world.host(&[("SYNAPSE_WORK_DIR", "/started")]).await;
    assert_eq!(
        work_dir(both.ask("config.get", json!({})).await.unwrap()),
        json!("/app")
    );

    // An empty variable is no variable.
    let mut empty = World::new().host(&[("SYNAPSE_WORK_DIR", "")]).await;
    assert!(work_dir(empty.ask("config.get", json!({})).await.unwrap())
        .as_str()
        .unwrap()
        .ends_with(&world_path_tail()));
}

#[tokio::test]
async fn a_tilde_in_a_setting_that_holds_a_folder_is_expanded_and_the_folder_is_what_is_kept() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    host.ask(
        "config.set",
        json!({ "patch": {
            "workDir": "~/work",
            "definitionPaths": ["~/defs"],
            "terminalFolder": "~",
        } }),
    )
    .await
    .unwrap();
    let config = host.ask("config.get", json!({})).await.unwrap()["config"].clone();
    assert_eq!(config["workDir"], json!(world.path("work")));
    assert_eq!(config["definitionPaths"], json!([world.path("defs")]));
    assert_eq!(
        config["terminalFolder"],
        json!(world.dir.path().to_string_lossy())
    );
}

#[tokio::test]
async fn only_the_directories_that_exist_are_listed_as_paths() {
    let world = World::new();
    let definitions = world.path("xdg/synapse-pipeline");
    fs::create_dir_all(&definitions).unwrap();
    let mut host = world.host(&[]).await;
    host.ask(
        "config.set",
        json!({ "patch": { "workDir": world.path("work"), "definitionPaths": [world.path("missing")] } }),
    )
    .await
    .unwrap();
    let paths = host.ask("config.get", json!({})).await.unwrap()["paths"].clone();
    assert_eq!(
        paths,
        json!({
            "definitionDirs": [definitions],
            "recordsDir": null,
        })
    );
    fs::create_dir_all(world.path("work/pipelines")).unwrap();
    let paths = host.ask("config.get", json!({})).await.unwrap()["paths"].clone();
    assert_eq!(paths["recordsDir"], json!(world.path("work/pipelines")));
}

#[tokio::test]
async fn a_definition_file_is_read_and_any_other_file_and_a_folder_listing_outside_the_roots_are_refused(
) {
    let world = World::new();
    let definitions = world.path("xdg/synapse-pipeline");
    fs::create_dir_all(&definitions).unwrap();
    fs::write(format!("{definitions}/P.synapse"), "Pipeline P {}").unwrap();
    fs::write(world.path("private.txt"), "secret").unwrap();
    let mut host = world.host(&[]).await;

    let read = host
        .ask(
            "fs.read",
            json!({ "path": format!("{definitions}/P.synapse") }),
        )
        .await;
    assert_eq!(read.unwrap(), json!({ "text": "Pipeline P {}" }));
    let outside = host
        .ask("fs.read", json!({ "path": world.path("private.txt") }))
        .await;
    assert_eq!(code(outside.unwrap_err()), ErrorCode::Forbidden);
    let listing = host
        .ask(
            "fs.list",
            json!({ "path": world.dir.path().to_string_lossy() }),
        )
        .await;
    assert_eq!(code(listing.unwrap_err()), ErrorCode::Forbidden);
    let bad = host.ask("fs.read", json!({ "path": 5 })).await;
    assert_eq!(code(bad.unwrap_err()), ErrorCode::BadRequest);
}

#[tokio::test]
async fn a_folder_is_listed_with_what_each_entry_is_sorted_by_name() {
    let world = World::new();
    let definitions = world.path("xdg/synapse-pipeline");
    fs::create_dir_all(format!("{definitions}/sub")).unwrap();
    fs::write(format!("{definitions}/b.synapse"), "x").unwrap();
    fs::write(format!("{definitions}/A.synapse"), "x").unwrap();
    let mut host = world.host(&[]).await;
    let list = host
        .ask("fs.list", json!({ "path": definitions }))
        .await
        .unwrap();
    let entries = list["entries"].as_array().unwrap();
    let names: Vec<&str> = entries
        .iter()
        .map(|e| e["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, vec!["A.synapse", "b.synapse", "sub"]);
    assert_eq!(entries[2]["isDir"], json!(true));
    assert_eq!(entries[0]["isDir"], json!(false));
    assert!(entries[0]["mtimeMs"].as_f64().unwrap() > 1.0e12);
}

#[tokio::test]
async fn a_file_that_is_too_large_is_refused() {
    let world = World::new();
    let definitions = world.path("xdg/synapse-pipeline");
    fs::create_dir_all(&definitions).unwrap();
    fs::write(
        format!("{definitions}/big.synapse"),
        vec![b'x'; 4 * 1024 * 1024 + 1],
    )
    .unwrap();
    let mut host = world.host(&[]).await;
    let error = host
        .ask(
            "fs.read",
            json!({ "path": format!("{definitions}/big.synapse") }),
        )
        .await;
    assert_eq!(code(error.unwrap_err()), ErrorCode::TooLarge);
}

#[tokio::test]
async fn an_allowed_subcommand_runs_and_the_others_are_refused_without_running() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let ok = host
        .ask(
            "cli",
            json!({ "binary": "synapse-pipeline", "args": ["show", "P", "--format", "json"] }),
        )
        .await
        .unwrap();
    assert_eq!(ok, json!({ "code": 0, "stdout": "ok", "stderr": "" }));
    assert_eq!(host.calls.lock().unwrap().len(), 1);
    assert_eq!(
        host.calls.lock().unwrap()[0].args,
        vec!["show", "P", "--format", "json"]
    );

    let refused = host
        .ask(
            "cli",
            json!({ "binary": "synapse-pipeline", "args": ["run", "P"] }),
        )
        .await;
    assert_eq!(code(refused.unwrap_err()), ErrorCode::BadRequest);
    assert_eq!(host.calls.lock().unwrap().len(), 1);

    // What is typed to the program goes to it.
    host.ask(
        "cli",
        json!({ "binary": "synapse", "args": ["vault-search", "--fields", "a"], "stdin": "{}" }),
    )
    .await
    .unwrap();
    assert_eq!(host.calls.lock().unwrap()[1].stdin.as_deref(), Some("{}"));
}

#[tokio::test]
async fn the_projects_are_listed_added_and_refused_when_taken_as_synapse_says() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    // The file is where the program says it is.
    let file = world.path("xdg/synapse/synapse-projects.conf");
    let listed = host
        .ask("registry.list", json!({ "kind": "projects" }))
        .await
        .unwrap();
    assert_eq!(
        listed,
        json!({ "kind": "projects", "list": { "projects": [], "file": file } })
    );

    let added = host
        .ask(
            "registry.add",
            json!({ "kind": "projects", "name": "thing", "prefix": "tg" }),
        )
        .await
        .unwrap();
    assert_eq!(
        added,
        json!({ "kind": "projects", "list": { "projects": [{ "name": "thing", "prefix": "tg" }], "file": file } })
    );
    let taken = host
        .ask(
            "registry.add",
            json!({ "kind": "projects", "name": "thing", "prefix": "other" }),
        )
        .await;
    let (taken_code, taken_message) = taken.unwrap_err();
    assert_eq!(taken_code, ErrorCode::Conflict);
    // What the program said, without its own name in front.
    assert_eq!(
        taken_message,
        "thing is already a project, with the prefix tg."
    );
    let bad = host
        .ask(
            "registry.add",
            json!({ "kind": "projects", "name": "No Good", "prefix": "tg2" }),
        )
        .await;
    assert_eq!(code(bad.unwrap_err()), ErrorCode::Conflict);
    // The host holds no list of its own: the program was asked each time.
    let asked: Vec<Vec<String>> = host
        .calls
        .lock()
        .unwrap()
        .iter()
        .filter(|c| c.args.first().map(String::as_str) == Some("projects"))
        .map(|c| c.args.clone())
        .collect();
    assert_eq!(asked[0], vec!["projects", "--format", "json"]);
    assert!(asked
        .iter()
        .any(|a| a == &vec!["projects", "add", "thing", "tg"]));
}

#[tokio::test]
async fn the_projects_card_of_the_conventions_is_what_synapse_holds_and_is_added_to_through_it() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    host.pairs
        .lock()
        .unwrap()
        .push(("synapse".into(), "sb".into()));
    let listed = host
        .ask("registry.list", json!({ "kind": "conventions" }))
        .await
        .unwrap();
    let card = |answer: &Value| {
        answer["list"]["conventions"]
            .as_array()
            .unwrap()
            .iter()
            .find(|c| c["id"] == "projects")
            .unwrap()
            .clone()
    };
    assert_eq!(card(&listed)["entries"], json!([{ "text": "synapse=sb" }]));

    let added = host
        .ask(
            "registry.add",
            json!({ "kind": "conventions", "id": "projects", "entry": "thing = tg" }),
        )
        .await
        .unwrap();
    assert_eq!(
        card(&added)["entries"],
        json!([{ "text": "synapse=sb" }, { "text": "thing=tg" }])
    );
    let refused = host
        .ask(
            "registry.add",
            json!({ "kind": "conventions", "id": "projects", "entry": "other=sb" }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        refused,
        (
            ErrorCode::Conflict,
            "The prefix sb is already the prefix of synapse.".into()
        )
    );
    let no_pair = host
        .ask(
            "registry.add",
            json!({ "kind": "conventions", "id": "projects", "entry": "nopair" }),
        )
        .await
        .unwrap_err();
    assert_eq!(no_pair.0, ErrorCode::Conflict);
    assert!(no_pair.1.contains("name=prefix"));
}

#[tokio::test]
async fn the_conventions_are_listed_added_and_taken_out_and_only_the_conventions() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let listed = host
        .ask("registry.list", json!({ "kind": "conventions" }))
        .await
        .unwrap();
    assert_eq!(listed["kind"], "conventions");
    let all = listed["list"]["conventions"].as_array().unwrap();
    assert!(all
        .iter()
        .any(|c| c["id"] == "tags" && c["exists"] == json!(false)));

    let added = host
        .ask(
            "registry.add",
            json!({ "kind": "conventions", "id": "tags", "entry": "architecture" }),
        )
        .await
        .unwrap();
    let tags = added["list"]["conventions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["id"] == "tags")
        .unwrap()
        .clone();
    assert_eq!(tags["entries"], json!([{ "text": "architecture" }]));

    let removed = host
        .ask(
            "registry.remove",
            json!({ "kind": "conventions", "id": "tags", "entry": "architecture" }),
        )
        .await
        .unwrap();
    assert_eq!(removed["kind"], "conventions");
    let again = host
        .ask(
            "registry.remove",
            json!({ "kind": "conventions", "id": "tags", "entry": "architecture" }),
        )
        .await;
    assert_eq!(code(again.unwrap_err()), ErrorCode::NotFound);
    // Projects are not taken out here.
    let projects = host
        .ask(
            "registry.remove",
            json!({ "kind": "projects", "id": "x", "entry": "y" }),
        )
        .await;
    assert_eq!(code(projects.unwrap_err()), ErrorCode::BadRequest);
}

#[tokio::test]
async fn what_each_harness_has_installed_is_said_for_the_three() {
    let world = World::new();
    let mut host = world.host(&[("PATH", "")]).await;
    *host.result.lock().unwrap() = support::list_answer(&[]);
    let answer = host.ask("integrations", json!({})).await.unwrap();
    let harnesses: Vec<&str> = answer["harnesses"]
        .as_array()
        .unwrap()
        .iter()
        .map(|h| h["harness"].as_str().unwrap())
        .collect();
    assert_eq!(harnesses, vec!["Claude", "Codex", "Opencode"]);
    assert_eq!(answer["bundled"]["hook"], Value::Null);
    assert_eq!(
        host.calls.lock().unwrap().last().unwrap().args,
        ["harness", "list", "--json"]
    );
    host.result.lock().unwrap().code = 1;
    let failed = host.ask("integrations", json!({})).await;
    assert_eq!(code(failed.unwrap_err()), ErrorCode::Unavailable);
}

#[tokio::test]
async fn the_diagnosis_is_what_the_doctor_printed() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    *host.result.lock().unwrap() = synapse_desktop_host::messages::CliResult {
        code: 0,
        stdout: json!({
            "format": "synapse-doctor/v1",
            "checks": [{ "key": "git", "name": "git", "status": "ok", "detail": "found", "value": "/usr/bin/git" }],
            "counts": { "ok": 1, "warn": 0, "fail": 0 },
        })
        .to_string(),
        stderr: String::new(),
    };
    let answer = host.ask("diagnose", json!({})).await.unwrap();
    assert_eq!(answer["counts"], json!({ "ok": 1, "warn": 0, "fail": 0 }));
    assert_eq!(answer["findings"][0]["key"], "git");

    // A doctor that printed nothing is a failure of what the host depends on.
    *host.result.lock().unwrap() = synapse_desktop_host::messages::CliResult {
        code: 2,
        stdout: String::new(),
        stderr: "usage".into(),
    };
    let error = host.ask("diagnose", json!({})).await.unwrap_err();
    assert_eq!(error, (ErrorCode::Unavailable, "usage".to_string()));
}

#[tokio::test]
async fn the_models_of_a_harness_are_listed_and_read_again_only_when_asked_to() {
    let world = World::new();
    let mut host = world.host(&[]).await;
    let list = |ids: &[&str]| synapse_desktop_host::messages::ModelCatalog {
        models: ids
            .iter()
            .map(|id| synapse_desktop_host::messages::ModelOption {
                id: id.to_string(),
                provider: None,
                available: true,
                detail: None,
            })
            .collect(),
        note: None,
        read_at: None,
    };
    host.models.lock().unwrap().insert(
        synapse_desktop_host::messages::Harness::Claude,
        list(&["sonnet"]),
    );
    let first = host
        .ask("models.get", json!({ "harness": "Claude" }))
        .await
        .unwrap();
    assert_eq!(first["models"][0]["id"], "sonnet");
    assert!(first["readAt"].is_string());

    // The harness has another list now, which is not read until it is asked to.
    host.models.lock().unwrap().insert(
        synapse_desktop_host::messages::Harness::Claude,
        list(&["opus"]),
    );
    let kept = host
        .ask("models.get", json!({ "harness": "Claude" }))
        .await
        .unwrap();
    assert_eq!(kept["models"][0]["id"], "sonnet");
    let again = host
        .ask(
            "models.get",
            json!({ "harness": "Claude", "refresh": true }),
        )
        .await
        .unwrap();
    assert_eq!(again["models"][0]["id"], "opus");

    let bad = host.ask("models.get", json!({ "harness": "Gemini" })).await;
    assert_eq!(code(bad.unwrap_err()), ErrorCode::BadRequest);
}

#[tokio::test]
async fn the_sessions_and_folders_the_harnesses_remember_are_listed_for_the_three() {
    let world = World::new();
    let here = world.path("here");
    fs::create_dir_all(&here).unwrap();
    fs::write(
        world.path(".claude.json"),
        json!({ "projects": { here.clone(): { "hasTrustDialogAccepted": true, "lastSessionModified": 5000 } } }).to_string(),
    )
    .unwrap();
    let sessions = world.path(".claude/projects/-here");
    fs::create_dir_all(&sessions).unwrap();
    fs::write(
        format!("{sessions}/abc.jsonl"),
        format!(
            "{}\n{}\n",
            json!({ "type": "user", "cwd": here }),
            json!({ "type": "ai-title", "aiTitle": "Work on it" })
        ),
    )
    .unwrap();
    let mut host = world.host(&[]).await;

    let folders = host
        .ask("history.get", json!({ "what": "workspaces" }))
        .await
        .unwrap();
    assert_eq!(folders["what"], "workspaces");
    assert_eq!(
        folders["workspaces"]["Claude"],
        json!([{ "path": here, "lastUsed": "1970-01-01T00:00:05.000Z" }])
    );
    assert_eq!(folders["workspaces"]["Codex"], json!([]));
    assert_eq!(folders["workspaces"]["Opencode"], json!([]));

    let past = host
        .ask("history.get", json!({ "what": "sessions" }))
        .await
        .unwrap();
    assert_eq!(past["sessions"]["Claude"][0]["id"], "abc");
    assert_eq!(past["sessions"]["Claude"][0]["title"], "Work on it");
    assert_eq!(past["sessions"]["Claude"][0]["path"], json!(here));
}

/// The end of the default work directory, as the host spells it on this platform.
fn world_path_tail() -> String {
    [".cache", "synapse", "work"].join(std::path::MAIN_SEPARATOR_STR)
}
