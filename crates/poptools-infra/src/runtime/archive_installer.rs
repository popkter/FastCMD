use std::{
    fs::{self, File},
    io::{self, BufReader, Read, Seek},
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};

use flate2::read::GzDecoder;
use poptools_domain::{single_path_segment, HashAlgorithm};
use sha2::{Digest, Sha256, Sha512};
use tempfile::Builder;

use super::links::link_within_tree;
use crate::InfraError;

pub struct ArchiveInstaller;

impl ArchiveInstaller {
    pub fn verify(
        archive: &Path,
        algorithm: HashAlgorithm,
        expected: &str,
    ) -> Result<(), InfraError> {
        verify_reader(&mut File::open(archive)?, algorithm, expected)
    }

    /// Extract the verified bytes of ZIP, NuGet, tar, or gzip-compressed tar packages.
    pub fn extract_verified(
        archive: &Path,
        destination: &Path,
        algorithm: HashAlgorithm,
        expected: &str,
    ) -> Result<(), InfraError> {
        extract_file(
            verified_snapshot(archive, algorithm, expected)?,
            destination,
        )
    }

    /// The plugin transaction already owns this unpublished directory and its cleanup.
    /// Populate it in place so Windows never has to rename a scanned runtime.
    pub(super) fn unpack_plugin(
        archive: &Path,
        destination: &Path,
        algorithm: HashAlgorithm,
        expected: &str,
        cancel: &AtomicBool,
    ) -> Result<(), InfraError> {
        check_cancel(cancel)?;
        let file = verified_snapshot(archive, algorithm, expected)?;
        fs::create_dir(destination)?;
        unpack(file, &destination.canonicalize()?, cancel)
    }

    pub fn extract(archive: &Path, destination: &Path) -> Result<(), InfraError> {
        extract_file(File::open(archive)?, destination)
    }
}

fn verified_snapshot(
    archive: &Path,
    algorithm: HashAlgorithm,
    expected: &str,
) -> Result<File, InfraError> {
    // Snapshot before hashing so a concurrent in-place edit cannot change
    // the bytes used by the extractor after verification.
    let mut file = tempfile::tempfile()?;
    io::copy(&mut File::open(archive)?, &mut file)?;
    file.rewind()?;
    verify_reader(&mut file, algorithm, expected)?;
    file.rewind()?;
    Ok(file)
}

fn verify_reader(
    file: &mut File,
    algorithm: HashAlgorithm,
    expected: &str,
) -> Result<(), InfraError> {
    fn digest<D: Digest + io::Write>(file: &mut File, mut hasher: D) -> io::Result<String> {
        io::copy(file, &mut hasher)?;
        Ok(hex::encode(hasher.finalize()))
    }
    let length = match algorithm {
        HashAlgorithm::Sha256 => 64,
        HashAlgorithm::Sha512 => 128,
    };
    if expected.len() != length || !expected.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(InfraError::Invalid("invalid archive checksum".into()));
    }
    let actual = match algorithm {
        HashAlgorithm::Sha256 => digest(file, Sha256::new())?,
        HashAlgorithm::Sha512 => digest(file, Sha512::new())?,
    };
    if !actual.eq_ignore_ascii_case(expected) {
        return Err(InfraError::Invalid("archive checksum mismatch".into()));
    }
    Ok(())
}

fn invalid(message: &str) -> InfraError {
    InfraError::Invalid(message.into())
}

fn relative(name: &str, allow_parent: bool) -> Result<PathBuf, InfraError> {
    if name.is_empty() || name.starts_with(['/', '\\']) {
        return Err(invalid("archive path must be relative"));
    }
    let mut path = PathBuf::new();
    for component in name.split(['/', '\\']) {
        match component {
            "" | "." => {}
            ".." if allow_parent => path.push(component),
            part if single_path_segment(part) => path.push(part),
            _ => return Err(invalid("invalid component in archive path")),
        }
    }
    Ok(path)
}

struct Link {
    path: PathBuf,
    target: PathBuf,
    hard: bool,
}

fn extract_file(file: File, destination: &Path) -> Result<(), InfraError> {
    let parent = destination
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    fs::create_dir_all(parent)?;
    let existing = match fs::symlink_metadata(destination) {
        Ok(m) if m.is_dir() && fs::read_dir(destination)?.next().is_none() => true,
        Ok(_) => {
            return Err(invalid(
                "archive destination must be new or an empty directory",
            ))
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => false,
        Err(e) => return Err(e.into()),
    };
    let staging = Builder::new().prefix(".extract-").tempdir_in(parent)?;
    let root = staging.path().canonicalize()?;
    unpack(file, &root, &AtomicBool::new(false))?;
    if existing {
        fs::remove_dir(destination)?;
    }
    if let Err(err) = publish_directory(staging.path(), destination) {
        if existing {
            let _ = fs::create_dir(destination);
        }
        return Err(err.into());
    }
    let _ = staging.keep();
    Ok(())
}

fn publish_directory(staged: &Path, destination: &Path) -> io::Result<()> {
    // Windows scanners can briefly hold handles inside a newly extracted tree.
    #[cfg(windows)]
    for millis in [50, 100, 200, 400, 800, 1600] {
        match fs::rename(staged, destination) {
            Err(e) if matches!(e.raw_os_error(), Some(5 | 32)) && !destination.try_exists()? => {
                std::thread::sleep(std::time::Duration::from_millis(millis));
            }
            result => return result,
        }
    }
    fs::rename(staged, destination)
}

fn unpack(mut file: File, root: &Path, cancel: &AtomicBool) -> Result<(), InfraError> {
    let mut signature = [0; 4];
    file.read_exact(&mut signature)?;
    file.rewind()?;
    let mut links = Vec::new();
    if matches!(&signature, b"PK\x03\x04" | b"PK\x05\x06" | b"PK\x07\x08") {
        extract_zip(file, root, &mut links, cancel)?;
    } else if signature.starts_with(&[0x1f, 0x8b]) {
        extract_tar(
            GzDecoder::new(BufReader::new(file)),
            root,
            &mut links,
            cancel,
        )?;
    } else {
        extract_tar(BufReader::new(file), root, &mut links, cancel)?;
    }
    check_cancel(cancel)?;
    install_links(root, links)
}

fn extract_zip(
    file: File,
    root: &Path,
    links: &mut Vec<Link>,
    cancel: &AtomicBool,
) -> Result<(), InfraError> {
    let mut archive = zip::ZipArchive::new(file).map_err(|e| invalid(&e.to_string()))?;
    for index in 0..archive.len() {
        check_cancel(cancel)?;
        let mut entry = archive
            .by_index(index)
            .map_err(|e| invalid(&e.to_string()))?;
        let path = root.join(relative(entry.name(), false)?);
        let mode = entry.unix_mode().unwrap_or(0o644);
        if mode & 0o170000 == 0o120000 {
            let mut target = String::new();
            entry.take(4097).read_to_string(&mut target)?;
            if target.len() > 4096 {
                return Err(invalid("archive link target too long"));
            }
            links.push(Link {
                path,
                target: relative(&target, true)?,
                hard: false,
            });
        } else if entry.is_dir() {
            fs::create_dir_all(path)?;
        } else {
            write_entry(&path, &mut entry, mode)?;
        }
    }
    Ok(())
}

fn extract_tar(
    reader: impl Read,
    root: &Path,
    links: &mut Vec<Link>,
    cancel: &AtomicBool,
) -> Result<(), InfraError> {
    for entry in tar::Archive::new(reader).entries()? {
        check_cancel(cancel)?;
        let mut entry = entry?;
        let name = entry.path_bytes();
        let path = root.join(relative(
            std::str::from_utf8(&name).map_err(|_| invalid("invalid archive filename"))?,
            false,
        )?);
        let kind = entry.header().entry_type();
        if kind.is_dir() {
            fs::create_dir_all(path)?;
        } else if kind.is_file() {
            let mode = entry.header().mode()?;
            write_entry(&path, &mut entry, mode)?;
        } else if kind.is_symlink() || kind.is_hard_link() {
            let target = entry
                .link_name_bytes()
                .ok_or_else(|| invalid("missing archive link target"))?;
            let target =
                std::str::from_utf8(&target).map_err(|_| invalid("invalid archive link target"))?;
            links.push(Link {
                path,
                target: relative(target, kind.is_symlink())?,
                hard: kind.is_hard_link(),
            });
        } else {
            return Err(invalid("unsupported tar entry type"));
        }
    }
    Ok(())
}

fn write_entry(path: &Path, reader: &mut impl Read, mode: u32) -> Result<(), InfraError> {
    let parent = path
        .parent()
        .ok_or_else(|| invalid("missing archive entry parent"))?;
    fs::create_dir_all(parent)?;
    let at_path = |error: io::Error| {
        io::Error::new(
            error.kind(),
            format!("extracting {}: {error}", path.display()),
        )
    };
    let mut file = File::options()
        .write(true)
        .create_new(true)
        .open(path)
        .map_err(at_path)?;
    io::copy(reader, &mut file).map_err(at_path)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        file.set_permissions(fs::Permissions::from_mode(mode & 0o777))?;
    }
    #[cfg(not(unix))]
    let _ = mode;
    Ok(())
}

// Defer links until all ordinary files have been created. Resolve each target
// through previously validated links before publishing the next one.
fn install_links(root: &Path, mut pending: Vec<Link>) -> Result<(), InfraError> {
    while !pending.is_empty() {
        let count = pending.len();
        let mut deferred = Vec::new();
        for link in pending {
            let parent = link
                .path
                .parent()
                .ok_or_else(|| invalid("missing link parent"))?;
            fs::create_dir_all(parent)?;
            if !parent.canonicalize()?.starts_with(root) {
                return Err(invalid("archive link parent escapes destination"));
            }
            let base = if link.hard { root } else { parent };
            // Check the lexical boundary as well, even when the target is missing.
            let mut depth = base
                .strip_prefix(root)
                .map_err(|_| invalid("invalid link parent"))?
                .components()
                .count();
            for part in link.target.components() {
                if part == std::path::Component::ParentDir {
                    depth = depth
                        .checked_sub(1)
                        .ok_or_else(|| invalid("archive link escapes destination"))?;
                } else {
                    depth += 1;
                }
            }
            let target = match base.join(&link.target).canonicalize() {
                Ok(path) if path.starts_with(root) => path,
                Ok(_) => return Err(invalid("archive link escapes destination")),
                Err(err) if err.kind() == io::ErrorKind::NotFound => {
                    deferred.push(link);
                    continue;
                }
                Err(err) => return Err(err.into()),
            };
            if link.hard {
                if !target.is_file() {
                    return Err(invalid("archive hard link must target a file"));
                }
                fs::hard_link(target, link.path)?;
            } else {
                link_within_tree(root, &parent.canonicalize()?, &target, &link.path)?;
            }
        }
        if count == deferred.len() {
            return Err(invalid("unresolved or cyclic archive link"));
        }
        pending = deferred;
    }
    Ok(())
}

pub(super) fn check_cancel(cancel: &AtomicBool) -> Result<(), InfraError> {
    if cancel.load(Ordering::Acquire) {
        Err(InfraError::Invalid("已取消安装".into()))
    } else {
        Ok(())
    }
}
