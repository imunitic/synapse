//! The desktop app: a window that shows the web app, with the host in the same process. The page and
//! the host talk by the messages of the protocol over a Link made of Tauri's IPC: `bus_connect` opens
//! one, `bus_send` sends the host a message, and what the host says comes back on the channel the
//! page gave. The host reads and writes files and runs programs itself, so the window is given no
//! file or shell access of its own. A `synapse://` link that the system hands to the app goes to the
//! page on a channel of its own, which the page gives with `links_listen`.

use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use synapse_desktop_host::agent_runs::{self, Listening};
use synapse_desktop_host::app_links::AppLinks;
use synapse_desktop_host::environment::{join_paths, split_paths, Environment};
use synapse_desktop_host::host::Host;
use synapse_desktop_host::link::link_pair;
use synapse_desktop_host::login_path::{starting_environment, BACKGROUND_LIMIT, LIMIT};
use synapse_desktop_host::protocol::{ClientMessage, HostKind};
use synapse_desktop_host::status::LoginPath;
use tauri::ipc::Channel;
use tauri::{AppHandle, Manager, State};
use tauri_plugin_deep_link::DeepLinkExt;
use tokio::sync::mpsc::UnboundedSender;

/// How long quitting waits for the host to stop its runs and end its terminal sessions.
const SHUTDOWN_LIMIT: Duration = Duration::from_secs(3);

type Connections = Arc<Mutex<HashMap<u64, UnboundedSender<ClientMessage>>>>;

struct App {
    host: Arc<Host>,
    connections: Connections,
    next: AtomicU64,
}

/// Opens a connection to the host. What the host says goes to `on_message`, and `{"kind":"close"}`
/// when the connection ends; the answer is the connection's number.
#[tauri::command]
async fn bus_connect(app: State<'_, App>, on_message: Channel<Value>) -> Result<u64, String> {
    let id = app.next.fetch_add(1, Ordering::SeqCst);
    let (mut client, host) = link_pair();
    app.host.connect(host);
    app.connections.lock().unwrap().insert(id, client.outgoing);
    let connections = app.connections.clone();
    tauri::async_runtime::spawn(async move {
        while let Some(message) = client.incoming.recv().await {
            let Ok(value) = serde_json::to_value(&message) else {
                continue;
            };
            // The page that opened the channel is gone: its connection ends with it.
            if on_message.send(value).is_err() {
                break;
            }
        }
        connections.lock().unwrap().remove(&id);
        let _ = on_message.send(json!({ "kind": "close" }));
    });
    Ok(id)
}

/// Sends the host a message. What is not a message is dropped, as the WebSocket host does.
#[tauri::command]
async fn bus_send(app: State<'_, App>, connection: u64, message: Value) -> Result<(), String> {
    let Some(parsed) = ClientMessage::parse(&message.to_string()) else {
        return Ok(());
    };
    let sender = app.connections.lock().unwrap().get(&connection).cloned();
    match sender {
        Some(sender) => sender
            .send(parsed)
            .map_err(|_| "the connection is closed".to_string()),
        None => Err("there is no such connection".to_string()),
    }
}

#[tauri::command]
async fn bus_close(app: State<'_, App>, connection: u64) -> Result<(), String> {
    // Dropping the sender ends the host's end of the connection, which detaches its sessions.
    app.connections.lock().unwrap().remove(&connection);
    Ok(())
}

/// Sends the page the `synapse://` links from now on, and the one that waits for a page. A page that
/// was loaded again takes the place of the one before it.
#[tauri::command]
async fn links_listen(
    links: State<'_, Arc<AppLinks>>,
    on_link: Channel<String>,
) -> Result<(), String> {
    links.listen(move |link| on_link.send(link).is_ok());
    Ok(())
}

fn bring_to_front(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

/// Hands every link the system opens to the page, the one that started the app included.
fn receive_links(app: &AppHandle) -> tauri_plugin_deep_link::Result<()> {
    let links = app.state::<Arc<AppLinks>>().inner().clone();
    let front = app.clone();
    let opened = links.clone();
    app.deep_link().on_open_url(move |event| {
        for url in event.urls() {
            opened.arrive(url.into());
        }
        bring_to_front(&front);
    });
    if let Some(urls) = app.deep_link().get_current()? {
        for url in urls {
            links.arrive(url.into());
        }
        bring_to_front(app);
    }
    // An AppImage is not installed, so nothing else registers its scheme, and it may have moved
    // since the last start.
    #[cfg(target_os = "linux")]
    if app.env().appimage.is_some() {
        if let Err(error) = app.deep_link().register_all() {
            eprintln!("synapse:// links could not be registered: {error}");
        }
    }
    Ok(())
}

/// What the app brings with it: its programs on the PATH of everything it starts, and the folders
/// with the skills and harness files of the `synapse` packages.
fn bundled(resources: &Path, environment: Environment) -> (Environment, Vec<PathBuf>) {
    let mut roots = vec![
        resources.join("packages").join("synapse-pipeline"),
        resources.join("packages").join("synapse"),
    ];
    let mut dirs = vec![resources.join("bin")];
    // A build that is run from the checkout, without a bundle, finds the programs and packages there.
    if cfg!(debug_assertions) {
        let checkout = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        dirs.push(checkout.join("synapse_cli").join("bin"));
        dirs.push(checkout.join("synapse_pipeline").join("bin"));
        roots.push(checkout.join("packages").join("synapse-pipeline"));
        roots.push(checkout.join("packages").join("synapse"));
    }
    let existing = environment.env.get("PATH").cloned().unwrap_or_default();
    let mut parts: Vec<String> = dirs
        .iter()
        .filter(|d| d.is_dir())
        .map(|d| d.to_string_lossy().to_string())
        .collect();
    parts.extend(split_paths(&existing).into_iter().map(String::from));
    let mut environment = environment;
    environment.env.insert("PATH".into(), join_paths(&parts));
    (environment, roots)
}

/// This process's environment with the PATH `login_path` decides on, so that the harnesses, shells and
/// programs the app starts are found also when it was opened from Finder or the Dock.
fn login_environment() -> Environment {
    let environment = Environment::from_process();
    if cfg!(windows) {
        return environment;
    }
    let login = LoginPath::shell(&environment);
    tauri::async_runtime::block_on(starting_environment(
        environment,
        login,
        LIMIT,
        BACKGROUND_LIMIT,
    ))
}

fn main() {
    let builder = tauri::Builder::default();
    // These systems open a link by starting the app again. The second one hands its link to the
    // first and ends, so this comes before every other plugin.
    #[cfg(any(target_os = "linux", windows))]
    let builder = builder.plugin(tauri_plugin_single_instance::init(|app, _, _| {
        bring_to_front(app)
    }));
    builder
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_dialog::init())
        // The system notification when a run starts waiting for a person.
        .plugin(tauri_plugin_notification::init())
        // The page opens an address through one function of its own, so the plugin does not handle
        // clicks on links itself.
        .plugin(
            tauri_plugin_opener::Builder::new()
                .open_js_links_on_click(false)
                .build(),
        )
        .manage(Arc::<AppLinks>::default())
        .setup(|app| {
            receive_links(app.handle())?;
            let resources = app.path().resource_dir()?;
            let (environment, roots) = bundled(&resources, login_environment());
            // Where an agent's interactive run in a tab is handed to. Without it, tabs are not
            // told of one, and such a run stays in the agent's own shell.
            let runs = agent_runs::listen()
                .map_err(|error| eprintln!("agent runs: {error}"))
                .ok();
            let tabs = runs
                .as_ref()
                .map(Listening::environment)
                .unwrap_or_default();
            let host = Arc::new(Host::system_with_terminals(
                environment,
                HostKind::Tauri,
                roots,
                BTreeMap::new(),
                tabs,
            ));
            if let Some(runs) = runs {
                tauri::async_runtime::spawn(host.serve_agent_runs(runs));
            }
            let refreshing = host.clone();
            tauri::async_runtime::spawn(async move { refreshing.refresh_models().await });
            app.manage(App {
                host,
                connections: Arc::default(),
                next: AtomicU64::new(1),
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            bus_connect,
            bus_send,
            bus_close,
            links_listen
        ])
        .build(tauri::generate_context!())
        .expect("the app failed to start")
        .run(|app, event| {
            // Tauri sends Exit once, just before the process ends, whatever started the quit:
            // nothing the app started may outlive it.
            if let tauri::RunEvent::Exit = event {
                if let Some(state) = app.try_state::<App>() {
                    let host = state.host.clone();
                    tauri::async_runtime::block_on(host.shutdown(SHUTDOWN_LIMIT));
                }
            }
        });
}
