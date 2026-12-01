//! The Home cards: the scratchpad folder each card's runs work in.

use crate::config::is_execution_id;
use crate::dispatch::HostError;
use std::fs;
use std::path::{Path, PathBuf};

/// The folder a Home card's runs work in, `<work dir>/home/<card id>`, made when it is not there yet.
/// The card id is checked first, so the folder cannot be outside `home`.
pub fn card_folder(work_dir: &Path, card: &str) -> Result<PathBuf, HostError> {
    if !is_execution_id(card) {
        return Err(HostError::bad_request(
            "a card id is 1 to 64 letters, digits, - or _",
        ));
    }
    let folder = work_dir.join("home").join(card);
    fs::create_dir_all(&folder).map_err(|e| HostError::internal(e.to_string()))?;
    Ok(folder)
}
