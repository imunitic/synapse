//! The links of the host's terminals: the hub hands a link to the page that subscribed last, and the
//! route takes a link only with the links token.

use std::sync::{Arc, Mutex};
use synapse_desktop_host::protocol::Topic;
use synapse_desktop_host::terminal_links::{is_app_link, links_environment, serve, LinkHub, Show};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

fn recorder() -> (Arc<Mutex<Vec<String>>>, Show) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let kept = seen.clone();
    (seen, Arc::new(move |link| kept.lock().unwrap().push(link)))
}

#[test]
fn the_page_that_subscribed_last_gets_the_link() {
    let hub = LinkHub::default();
    assert!(!hub.deliver("synapse://note/a"));
    let (first, show_first) = recorder();
    let (second, show_second) = recorder();
    let stop_first = hub.subscribe(show_first);
    let stop_second = hub.subscribe(show_second);
    assert!(hub.deliver("synapse://note/a"));
    stop_second();
    assert!(hub.deliver("synapse://note/b"));
    assert_eq!(*first.lock().unwrap(), ["synapse://note/b"]);
    assert_eq!(*second.lock().unwrap(), ["synapse://note/a"]);
    stop_first();
    assert!(!hub.deliver("synapse://note/c"));
}

#[test]
fn an_app_link_starts_with_the_scheme_and_has_no_control_character() {
    assert!(is_app_link("synapse://note/synapse-180"));
    assert!(is_app_link("SYNAPSE://note/a"));
    assert!(!is_app_link("https://example.com"));
    assert!(!is_app_link("synapse://note/a\nb"));
    assert!(!is_app_link("synapse:"));
}

#[test]
fn links_is_a_topic_and_the_terminals_learn_the_route() {
    assert!(Topic::parse("links").is_some());
    let variables = links_environment("127.0.0.1:4000", "tok");
    assert_eq!(
        variables.get("SYNAPSE_DESKTOP_LINKS").map(String::as_str),
        Some("http://127.0.0.1:4000/links")
    );
    assert_eq!(
        variables
            .get("SYNAPSE_DESKTOP_LINKS_TOKEN")
            .map(String::as_str),
        Some("tok")
    );
}

async fn post(address: &str, method: &str, path: &str, token: &str, body: &str) -> String {
    let mut stream = TcpStream::connect(address).await.unwrap();
    let request = format!(
        "{method} {path} HTTP/1.1\r\nhost: {address}\r\nauthorization: Bearer {token}\r\ncontent-length: {}\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(request.as_bytes()).await.unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).await.unwrap();
    response
}

fn status(response: &str) -> &str {
    response.split(' ').nth(1).unwrap_or_default()
}

#[tokio::test]
async fn the_route_hands_a_link_to_the_page_and_refuses_the_rest() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
    let address = listener.local_addr().unwrap().to_string();
    let hub = LinkHub::default();
    tokio::spawn(serve(listener, hub.clone(), "secret".into()));

    let none = post(&address, "POST", "/links", "secret", "synapse://note/a").await;
    assert_eq!(status(&none), "409");
    assert!(none.ends_with(r#"{"shown":false}"#));

    let (seen, show) = recorder();
    let _stop = hub.subscribe(show);
    let taken = post(&address, "POST", "/links", "secret", "synapse://note/a\n").await;
    assert_eq!(status(&taken), "200");
    assert!(taken.ends_with(r#"{"shown":true}"#));

    for (method, path, token, body, expected) in [
        ("POST", "/links", "wrong", "synapse://note/b", "401"),
        ("POST", "/links", "secret", "https://example.com", "400"),
        ("GET", "/links", "secret", "", "405"),
        ("POST", "/other", "secret", "synapse://note/b", "404"),
    ] {
        let response = post(&address, method, path, token, body).await;
        assert_eq!(status(&response), expected, "{method} {path} {token}");
    }
    assert_eq!(*seen.lock().unwrap(), ["synapse://note/a"]);
}
