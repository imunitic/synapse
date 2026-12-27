//! The links of the app, `synapse://...`, between the system that hands them over and the page that
//! shows them. The newest link is kept until a page takes it, since a link can start the app and is
//! then there before the page is.

use std::sync::Mutex;

type Page = Box<dyn Fn(String) -> bool + Send>;

#[derive(Default)]
struct State {
    waiting: Option<String>,
    page: Option<Page>,
}

impl State {
    fn deliver(&mut self) {
        let (Some(link), Some(page)) = (&self.waiting, &self.page) else {
            return;
        };
        if page(link.clone()) {
            self.waiting = None;
        }
    }
}

/// The link that waits for a page, and what tells the page that one has come.
#[derive(Default)]
pub struct AppLinks {
    state: Mutex<State>,
}

impl AppLinks {
    /// Gives the link to the page. Without a page that takes it, the link waits in place of the one
    /// that waited before.
    pub fn arrive(&self, link: String) {
        let mut state = self.state.lock().unwrap();
        state.waiting = Some(link);
        state.deliver();
    }

    /// Links go to this page from now on and no longer to the one before it; a link that waits goes
    /// to it at once. `page` answers whether it took the link, and must not call back into this.
    pub fn listen(&self, page: impl Fn(String) -> bool + Send + 'static) {
        let mut state = self.state.lock().unwrap();
        state.page = Some(Box::new(page));
        state.deliver();
    }
}
