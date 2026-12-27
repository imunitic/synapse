//! Which PATH the app works with. An app opened from Finder or the Dock has only the system's short
//! PATH (`/usr/bin:/bin:/usr/sbin:/sbin`), so the login shell is asked for the user's, and the last
//! one it gave is kept on disk for when it is too slow to answer, as after the start of the machine.
//! Only the PATH is kept: the rest of a shell's environment can hold tokens.

use crate::environment::{join_paths, Environment};
use crate::inject::injected_dir;
use crate::status::{combined_path, LoginPath};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// How long the login shell has to answer while something waits for its PATH.
pub const LIMIT: Duration = Duration::from_secs(5);

/// How long it has when it is asked again in the background.
pub const BACKGROUND_LIMIT: Duration = Duration::from_secs(60);

/// Where the PATH came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Source {
    /// The login shell gave it just now.
    Shell,
    /// The login shell gave it before.
    Saved,
    /// The usual places of programs that exist on this machine.
    Usual,
}

/// The PATH the app works with, and where it came from.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Resolved {
    pub path: String,
    pub from: Source,
}

/// Where the last PATH a login shell gave is kept: `login-path` in the app's data folder.
pub fn saved_path_file(environment: &Environment) -> PathBuf {
    injected_dir(environment).with_file_name("login-path")
}

fn saved_path(file: &Path) -> Option<String> {
    std::fs::read_to_string(file)
        .ok()
        .filter(|path| !path.trim().is_empty())
}

/// Keeps `path` in `file`, which only the user can read: a temporary file is made that way.
fn save_path(file: &Path, path: &str) -> std::io::Result<()> {
    let dir = file.parent().unwrap_or(Path::new("."));
    std::fs::create_dir_all(dir)?;
    let mut temporary = tempfile::NamedTempFile::new_in(dir)?;
    temporary.write_all(path.as_bytes())?;
    temporary.persist(file)?;
    Ok(())
}

/// The usual places of programs that exist; none on Windows, where an app has the user's PATH.
fn usual_places(home: &Path, system: &[&str]) -> Vec<String> {
    if cfg!(windows) {
        return vec![];
    }
    let own = [".local/bin", "bin", ".cargo/bin", ".npm-global/bin"];
    system
        .iter()
        .map(PathBuf::from)
        .chain(own.iter().map(|place| home.join(place)))
        .filter(|place| place.is_absolute() && place.is_dir())
        .map(|place| place.to_string_lossy().to_string())
        .collect()
}

/// The PATH to work with: that of the login shell when it answers within `limit`, which is then
/// saved; else the one saved last; else the usual places of programs that exist on this machine.
/// This process's own directories come after it in every case.
pub async fn resolve_path(
    environment: &Environment,
    login: &LoginPath,
    limit: Duration,
) -> Resolved {
    let file = saved_path_file(environment);
    let answer = tokio::time::timeout(limit, login.read())
        .await
        .ok()
        .flatten();
    let (found, from) = if let Some(path) = answer {
        // One that cannot be kept is still the right one for now.
        let _ = save_path(&file, &path);
        (path, Source::Shell)
    } else if let Some(path) = saved_path(&file) {
        (path, Source::Saved)
    } else {
        let places = usual_places(&environment.home, login.system_places());
        (join_paths(&places), Source::Usual)
    };
    let own = environment.env.get("PATH").map(String::as_str);
    Resolved {
        path: combined_path(Some(&found), own),
        from,
    }
}

/// The environment the app starts with: this process's, with the PATH of `resolve_path`. When the
/// login shell did not answer within `limit`, it is asked again in the background, with
/// `background_limit`, so that its answer is saved for the next start.
pub async fn starting_environment(
    environment: Environment,
    login: LoginPath,
    limit: Duration,
    background_limit: Duration,
) -> Environment {
    let resolved = resolve_path(&environment, &login, limit).await;
    let mut started = environment.clone();
    started.env.insert("PATH".into(), resolved.path);
    if resolved.from != Source::Shell {
        tokio::spawn(async move { resolve_path(&environment, &login, background_limit).await });
    }
    started
}
