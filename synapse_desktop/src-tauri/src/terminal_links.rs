//! App links from programs in the host's own terminals, for the page that shows the app in a browser:
//! a program such as `synapse-open` posts a `synapse://` link to `/links` with the links token, and the
//! host pushes it on the `links` topic to the page that subscribed last, so the page shows it without a
//! reload. A page subscribes again when its window gets the focus, which makes it the last. The node
//! host does the same in `server/links.ts`.
//!
//! The links token lets its holder send a link and nothing else: it is not the page's token, which the
//! terminals never get.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

/// As long a link as `synapse-open` makes and the app reads.
const MAX_LINK_LENGTH: usize = 100_000;
/// The most a request may hold before its body: its line and its headers.
const MAX_HEAD: usize = 16 * 1024;

/// Shows a link on a page.
pub type Show = Arc<dyn Fn(String) + Send + Sync>;

/// The pages subscribed to the `links` topic, the last one last.
#[derive(Clone, Default)]
pub struct LinkHub {
    pages: Arc<Mutex<Vec<(u64, Show)>>>,
    next: Arc<AtomicU64>,
}

impl LinkHub {
    /// Calls `show` with each link sent while it is subscribed. Returns what ends the subscription.
    pub fn subscribe(&self, show: Show) -> Box<dyn FnOnce() + Send> {
        let id = self.next.fetch_add(1, Ordering::Relaxed);
        self.pages.lock().unwrap().push((id, show));
        let pages = self.pages.clone();
        Box::new(move || pages.lock().unwrap().retain(|(page, _)| *page != id))
    }

    /// Hands the link to the page that subscribed last; false when no page is subscribed.
    pub fn deliver(&self, link: &str) -> bool {
        let page = self
            .pages
            .lock()
            .unwrap()
            .last()
            .map(|(_, show)| show.clone());
        match page {
            Some(show) => {
                show(link.to_string());
                true
            }
            None => false,
        }
    }
}

/// Whether the text is a link the app could be asked to show: it starts with `synapse://`, it is not
/// too long and it has no control character. What it names is checked by the page, as for any link.
pub fn is_app_link(text: &str) -> bool {
    text.get(..10)
        .is_some_and(|scheme| scheme.eq_ignore_ascii_case("synapse://"))
        && text.chars().count() <= MAX_LINK_LENGTH
        && !text.chars().any(char::is_control)
}

/// A new links token, made per launch.
pub fn new_token() -> String {
    let mut bytes = [0u8; 24];
    getrandom::fill(&mut bytes).expect("the system has random bytes");
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// The variables a terminal of the host gets, so that `synapse-open` in it reaches the host.
pub fn links_environment(address: &str, token: &str) -> BTreeMap<String, String> {
    BTreeMap::from([
        (
            "SYNAPSE_DESKTOP_LINKS".to_string(),
            format!("http://{address}/links"),
        ),
        ("SYNAPSE_DESKTOP_LINKS_TOKEN".to_string(), token.to_string()),
    ])
}

/// Answers `POST /links` on the listener until the host ends: 200 `{"shown":true}` when a page took
/// the link, 409 when none is open, 401 for a wrong token, 400 for a body that is no app link, 405
/// for another method and 404 for another path.
pub async fn serve(listener: TcpListener, hub: LinkHub, token: String) {
    let token = Arc::new(token);
    while let Ok((stream, _)) = listener.accept().await {
        let hub = hub.clone();
        let token = token.clone();
        tokio::spawn(async move {
            let _ = answer(stream, &hub, &token).await;
        });
    }
}

async fn answer(mut stream: TcpStream, hub: &LinkHub, token: &str) -> std::io::Result<()> {
    let (status, body) = match read_request(&mut stream).await? {
        Err(status) => (status, r#"{"error":"bad request"}"#.to_string()),
        Ok(request) => handle(&request, hub, token),
    };
    let reason = match status {
        200 => "OK",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        _ => "Error",
    };
    let response = format!(
        "HTTP/1.1 {status} {reason}\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(response.as_bytes()).await?;
    stream.shutdown().await
}

struct Request {
    method: String,
    path: String,
    authorization: Option<String>,
    body: String,
}

fn handle(request: &Request, hub: &LinkHub, token: &str) -> (u16, String) {
    if request.path != "/links" {
        return (404, r#"{"error":"not found"}"#.into());
    }
    if request.method != "POST" {
        return (405, r#"{"error":"only POST"}"#.into());
    }
    if request.authorization.as_deref() != Some(&format!("Bearer {token}")) {
        return (401, r#"{"error":"not allowed"}"#.into());
    }
    let link = request.body.trim();
    if !is_app_link(link) {
        return (400, r#"{"error":"not an app link"}"#.into());
    }
    if hub.deliver(link) {
        (200, r#"{"shown":true}"#.into())
    } else {
        (409, r#"{"shown":false}"#.into())
    }
}

/// The line and the headers of a request, and what was read of its body with them.
pub(crate) struct Head {
    pub method: String,
    pub path: String,
    pub authorization: Option<String>,
    pub length: usize,
    pub rest: Vec<u8>,
}

/// The head of the request on the stream, or the status that refuses it.
pub(crate) async fn read_head(stream: &mut TcpStream) -> std::io::Result<Result<Head, u16>> {
    let mut data = Vec::new();
    let mut buffer = [0u8; 4096];
    let head_end = loop {
        if let Some(at) = data.windows(4).position(|w| w == b"\r\n\r\n") {
            break at;
        }
        if data.len() > MAX_HEAD {
            return Ok(Err(400));
        }
        let read = stream.read(&mut buffer).await?;
        if read == 0 {
            return Ok(Err(400));
        }
        data.extend_from_slice(&buffer[..read]);
    };
    let Ok(head) = std::str::from_utf8(&data[..head_end]) else {
        return Ok(Err(400));
    };
    let mut lines = head.split("\r\n");
    let mut first = lines.next().unwrap_or_default().split(' ');
    let method = first.next().unwrap_or_default().to_string();
    let path = first.next().unwrap_or_default().to_string();
    let mut length = 0usize;
    let mut authorization = None;
    for line in lines {
        let Some((name, value)) = line.split_once(':') else {
            continue;
        };
        let value = value.trim();
        if name.eq_ignore_ascii_case("content-length") {
            match value.parse() {
                Ok(n) => length = n,
                Err(_) => return Ok(Err(400)),
            }
        } else if name.eq_ignore_ascii_case("authorization") {
            authorization = Some(value.to_string());
        }
    }
    Ok(Ok(Head {
        method,
        path,
        authorization,
        length,
        rest: data[head_end + 4..].to_vec(),
    }))
}

/// The request, or the status that refuses it.
async fn read_request(stream: &mut TcpStream) -> std::io::Result<Result<Request, u16>> {
    let head = match read_head(stream).await? {
        Err(status) => return Ok(Err(status)),
        Ok(head) => head,
    };
    let length = head.length;
    if length > MAX_LINK_LENGTH * 4 {
        return Ok(Err(400));
    }
    let mut body = head.rest;
    let mut buffer = [0u8; 4096];
    while body.len() < length {
        let read = stream.read(&mut buffer).await?;
        if read == 0 {
            break;
        }
        body.extend_from_slice(&buffer[..read]);
    }
    body.truncate(length);
    let Ok(body) = String::from_utf8(body) else {
        return Ok(Err(400));
    };
    Ok(Ok(Request {
        method: head.method,
        path: head.path,
        authorization: head.authorization,
        body,
    }))
}
