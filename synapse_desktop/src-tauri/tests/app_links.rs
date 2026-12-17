//! Links that reach the desktop app, kept until a page listens.

use std::sync::{Arc, Mutex};
use synapse_desktop_host::app_links::AppLinks;

/// What one page was given.
#[derive(Clone, Default)]
struct Given(Arc<Mutex<Vec<String>>>);

impl Given {
    /// A page that notes each link and answers `takes`.
    fn page(&self, takes: bool) -> impl Fn(String) -> bool + Send + 'static {
        let given = self.0.clone();
        move |link| {
            given.lock().unwrap().push(link);
            takes
        }
    }

    fn links(&self) -> Vec<String> {
        self.0.lock().unwrap().clone()
    }
}

const FIRST: &str = "synapse://note/synapse-001";
const SECOND: &str = "synapse://pipeline/Develop_Feature";

#[test]
fn a_link_before_the_page_listens_is_delivered_once() {
    let links = AppLinks::default();
    links.arrive(FIRST.into());

    let page = Given::default();
    links.listen(page.page(true));
    assert_eq!(page.links(), [FIRST]);

    let reloaded = Given::default();
    links.listen(reloaded.page(true));
    assert!(reloaded.links().is_empty());
}

#[test]
fn a_page_that_listens_gets_each_link_as_it_arrives() {
    let links = AppLinks::default();
    let page = Given::default();
    links.listen(page.page(true));
    assert!(page.links().is_empty());

    links.arrive(FIRST.into());
    links.arrive(SECOND.into());
    assert_eq!(page.links(), [FIRST, SECOND]);
}

#[test]
fn only_the_newest_of_two_links_that_wait_is_delivered() {
    let links = AppLinks::default();
    links.arrive(FIRST.into());
    links.arrive(SECOND.into());

    let page = Given::default();
    links.listen(page.page(true));
    assert_eq!(page.links(), [SECOND]);
}

#[test]
fn a_link_the_page_does_not_take_is_left_for_the_next_page() {
    let links = AppLinks::default();
    let gone = Given::default();
    links.listen(gone.page(false));
    links.arrive(FIRST.into());
    assert_eq!(gone.links(), [FIRST]);

    let page = Given::default();
    links.listen(page.page(true));
    assert_eq!(page.links(), [FIRST]);
}

#[test]
fn a_second_page_replaces_the_first() {
    let links = AppLinks::default();
    let first = Given::default();
    let second = Given::default();
    links.listen(first.page(true));
    links.listen(second.page(true));

    links.arrive(FIRST.into());
    assert!(first.links().is_empty());
    assert_eq!(second.links(), [FIRST]);
}
