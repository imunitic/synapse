//! What a folder that may be a vault looks like, for the page that switches the vault, and making a
//! folder one; and one image of the vault, read through `synapse vault-read`.

use crate::cli::{CliBytesRunner, CliRun};
use crate::dispatch::HostError;
use crate::messages::{AppConfig, CliBinary, VaultImage, VaultInfo};
use crate::protocol::ErrorCode;
use std::fs;
use std::path::Path;

/// A walk stops after this many entries, so a folder that is not a vault, such as a home folder, does
/// not keep the app busy.
const MAX_ENTRIES: usize = 20_000;

/// Notes are Markdown files. Folders that start with a dot, such as `.git` and `.obsidian`, hold no
/// notes.
fn count_notes(root: &Path) -> (u64, bool) {
    let mut notes = 0;
    let mut seen = 0;
    let mut pending = vec![root.to_path_buf()];
    while let Some(dir) = pending.pop() {
        for entry in fs::read_dir(&dir).into_iter().flatten().flatten() {
            seen += 1;
            if seen > MAX_ENTRIES {
                return (notes, true);
            }
            let name = entry.file_name().to_string_lossy().to_string();
            // A link to a folder or a file is what it points to, as when a person looks at it.
            let Ok(kind) = fs::metadata(entry.path()) else {
                continue;
            };
            if kind.is_dir() {
                if !name.starts_with('.') {
                    pending.push(entry.path());
                }
            } else if kind.is_file() && name.ends_with(".md") {
                notes += 1;
            }
        }
    }
    (notes, false)
}

/// What the folder at `path` is: whether it is there, has an `Index.md` and is a git repository, and
/// how many notes it holds.
pub fn inspect_vault(path: &str) -> VaultInfo {
    let folder = Path::new(path);
    if !folder.is_dir() {
        return VaultInfo {
            path: path.into(),
            exists: false,
            has_index: false,
            is_git: false,
            notes: 0,
            capped: false,
        };
    }
    let (notes, capped) = count_notes(folder);
    VaultInfo {
        path: path.into(),
        exists: true,
        has_index: folder.join("Index.md").is_file(),
        is_git: folder.join(".git").is_dir(),
        notes,
        capped,
    }
}

/// Makes a folder a vault: the folder, and an `Index.md` made from the template the package ships when
/// there is none. What is in the folder is left as it is, the `Index.md` of a vault that has one
/// included.
pub fn seed_vault(path: &str, template: Option<&Path>) -> Result<(), HostError> {
    let folder = Path::new(path);
    if folder.exists() && !folder.is_dir() {
        return Err(HostError::conflict(format!("{path} is not a folder")));
    }
    let index = folder.join("Index.md");
    let seeded = index.is_file();
    // Nothing is made when what it is made from is not there.
    let template = template.filter(|t| t.is_file());
    if !seeded && template.is_none() {
        return Err(HostError::conflict(
            "The Index.md template of Synapse was not found.",
        ));
    }
    fs::create_dir_all(folder).map_err(|e| HostError::internal(e.to_string()))?;
    if seeded {
        return Ok(());
    }
    let text = fs::read(template.unwrap_or(Path::new("")))
        .map_err(|e| HostError::internal(e.to_string()))?;
    // `create_new`: a file that appeared meanwhile is not written over.
    match fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&index)
    {
        Ok(mut file) => {
            use std::io::Write;
            file.write_all(&text)
                .map_err(|e| HostError::internal(e.to_string()))
        }
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => Ok(()),
        Err(e) => Err(HostError::internal(e.to_string())),
    }
}

/// The MIME type of a path's image extension, or none when it is not a PNG, JPEG, GIF or WebP.
pub fn image_mime(path: &str) -> Option<&'static str> {
    let dot = path.rfind('.')?;
    if path.rfind('/').is_some_and(|slash| slash > dot) {
        return None;
    }
    match path[dot + 1..].to_ascii_lowercase().as_str() {
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "gif" => Some("image/gif"),
        "webp" => Some("image/webp"),
        _ => None,
    }
}

/// The reason a vault-relative image path is refused, or none when it may be read. The same rules
/// and messages as the Node host's `refuseImagePath`.
pub fn refuse_image_path(path: &str) -> Option<String> {
    let refusal = |text: &str| Some(text.to_string());
    let bytes = path.as_bytes();
    if path.is_empty() {
        return refusal("the path is empty");
    }
    if path.starts_with('/')
        || (bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':')
    {
        return refusal("the path must be relative");
    }
    if path.contains('\\') || path.contains('\0') {
        return refusal("the path holds a backslash or a NUL");
    }
    if path.split('/').any(|part| part == "..") {
        return refusal("the path must stay inside the vault");
    }
    if image_mime(path).is_none() {
        return refusal("only a PNG, JPEG, GIF or WebP image can be read");
    }
    None
}

const BASE64_ALPHABET: &[u8; 64] =
    b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/// Standard base64 with padding (RFC 4648), written here for this one use instead of a crate.
pub fn base64(bytes: &[u8]) -> String {
    let mut text = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for group in bytes.chunks(3) {
        let b = [
            group[0],
            group.get(1).copied().unwrap_or(0),
            group.get(2).copied().unwrap_or(0),
        ];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        for (i, shift) in [18, 12, 6, 0].into_iter().enumerate() {
            if i <= group.len() {
                text.push(BASE64_ALPHABET[((n >> shift) & 63) as usize] as char);
            } else {
                text.push('=');
            }
        }
    }
    text
}

/// One image of the vault, by its vault-relative path, as base64. A bad path is refused before
/// anything runs.
pub async fn vault_image(
    path: &str,
    config: AppConfig,
    run: &CliBytesRunner,
) -> Result<VaultImage, HostError> {
    if let Some(refusal) = refuse_image_path(path) {
        return Err(HostError::bad_request(refusal));
    }
    let mime = image_mime(path).unwrap_or("image/png");
    let result = run
        .run(CliRun::new(
            CliBinary::Synapse,
            &["vault-read", path],
            config,
        ))
        .await
        .map_err(HostError::unavailable)?;
    if result.too_large {
        return Err(HostError::new(
            ErrorCode::TooLarge,
            "the image is larger than 10 MB",
        ));
    }
    if result.code != 0 {
        let why = result.stderr.trim();
        return Err(HostError::not_found(if why.is_empty() {
            format!("{path} could not be read")
        } else {
            why.to_string()
        }));
    }
    Ok(VaultImage {
        mime: mime.to_string(),
        base64: base64(&result.stdout),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_the_rfc_4648_vectors() {
        let vectors = [
            ("", ""),
            ("f", "Zg=="),
            ("fo", "Zm8="),
            ("foo", "Zm9v"),
            ("foob", "Zm9vYg=="),
            ("fooba", "Zm9vYmE="),
            ("foobar", "Zm9vYmFy"),
        ];
        for (plain, encoded) in vectors {
            assert_eq!(base64(plain.as_bytes()), encoded, "{plain}");
        }
    }

    #[test]
    fn image_mime_knows_the_five_extensions_in_any_case() {
        assert_eq!(image_mime("assets/a.PNG"), Some("image/png"));
        assert_eq!(image_mime("a.jpg"), Some("image/jpeg"));
        assert_eq!(image_mime("a.jpeg"), Some("image/jpeg"));
        assert_eq!(image_mime("a.gif"), Some("image/gif"));
        assert_eq!(image_mime("a.webp"), Some("image/webp"));
        assert_eq!(image_mime("a.svg"), None);
        assert_eq!(image_mime("a.d/b"), None);
    }

    #[test]
    fn refuse_image_path_refuses_what_leaves_the_vault_or_is_not_an_image() {
        assert_eq!(refuse_image_path("assets/a.png"), None);
        for bad in [
            "",
            "/a.png",
            "C:a.png",
            "../a.png",
            "a/../b.png",
            "a\\b.png",
            "a\0.png",
            "a.svg",
        ] {
            assert!(refuse_image_path(bad).is_some(), "{bad:?}");
        }
    }
}
