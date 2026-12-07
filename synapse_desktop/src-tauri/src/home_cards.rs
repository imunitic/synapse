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

/// The folder a Home card's runs are recorded in, `<work dir>/home-records/<card id>`, made when it is
/// not there yet. The card id is checked first, so the folder cannot be outside `home-records`.
pub fn card_records(work_dir: &Path, card: &str) -> Result<PathBuf, HostError> {
    if !is_execution_id(card) {
        return Err(HostError::bad_request(
            "a card id is 1 to 64 letters, digits, - or _",
        ));
    }
    let folder = work_dir.join("home-records").join(card);
    fs::create_dir_all(&folder).map_err(|e| HostError::internal(e.to_string()))?;
    Ok(folder)
}

/// Whether `records` is a card's records folder of `work_dir`: `<work dir>/home-records/<card id>`.
pub fn is_card_records(work_dir: &Path, records: &Path) -> bool {
    records.is_absolute()
        && records.parent() == Some(work_dir.join("home-records").as_path())
        && records
            .file_name()
            .and_then(|name| name.to_str())
            .is_some_and(is_execution_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_work_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("home-cards-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn card_records_makes_the_folder_under_home_records() {
        let work = temp_work_dir("records");
        let folder = card_records(&work, "card-1").unwrap();
        assert_eq!(folder, work.join("home-records").join("card-1"));
        assert!(folder.is_dir());
        fs::remove_dir_all(&work).unwrap();
    }

    #[test]
    fn card_records_refuses_a_card_id_with_a_separator_or_a_dot() {
        let work = temp_work_dir("refuse");
        for card in ["../x", "a/b", "a.b", ""] {
            assert!(card_records(&work, card).is_err(), "{card}");
        }
        assert!(!work.join("home-records").exists());
        fs::remove_dir_all(&work).unwrap();
    }

    #[test]
    fn only_a_card_folder_directly_under_home_records_is_a_card_records_folder() {
        let work = std::env::temp_dir().join("w");
        let records = work.join("home-records");
        assert!(is_card_records(&work, &records.join("card-1")));
        let others = [
            records.clone(),
            records.join("a").join("b"),
            records.join("..").join("x"),
            work.join("home").join("card-1"),
            work.join("pipelines"),
            std::env::temp_dir()
                .join("x")
                .join("home-records")
                .join("card-1"),
            PathBuf::from("home-records").join("card-1"),
        ];
        for other in &others {
            assert!(!is_card_records(&work, other), "{}", other.display());
        }
    }
}
