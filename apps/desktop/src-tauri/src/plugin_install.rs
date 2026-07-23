//! Plugin package validation (zip path/symlink/size/manifest) — phase 3.
//! Network/FS install paths stay out of frontend; only validated packages enable.

use serde::Deserialize;
use std::path::{Component, Path};

pub const MAX_PACKAGE_BYTES: u64 = 5 * 1024 * 1024; // 5 MiB
pub const MAX_ENTRY_BYTES: u64 = 2 * 1024 * 1024;

#[derive(Debug, Deserialize)]
pub struct PluginManifestV1 {
    #[serde(rename = "schemaVersion")]
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    pub version: String,
    pub runtime: String,
    pub entry: String,
}

#[derive(Debug, PartialEq, Eq)]
pub enum InstallError {
    TooLarge,
    PathTraversal,
    AbsolutePath,
    SymlinkDenied,
    InvalidManifest(&'static str),
    MissingManifest,
}

/// Reject zip entry names that escape the install root.
pub fn validate_entry_path(name: &str) -> Result<(), InstallError> {
    if name.is_empty() {
        return Err(InstallError::InvalidManifest("empty path"));
    }
    if name.starts_with('/') || name.starts_with('\\') {
        return Err(InstallError::AbsolutePath);
    }
    let path = Path::new(name);
    for c in path.components() {
        match c {
            Component::ParentDir => return Err(InstallError::PathTraversal),
            Component::RootDir | Component::Prefix(_) => return Err(InstallError::AbsolutePath),
            Component::Normal(s) => {
                let s = s.to_string_lossy();
                if s.contains('\0') {
                    return Err(InstallError::InvalidManifest("nul in path"));
                }
            }
            Component::CurDir => {}
        }
    }
    Ok(())
}

pub fn validate_package_size(total_bytes: u64) -> Result<(), InstallError> {
    if total_bytes > MAX_PACKAGE_BYTES {
        Err(InstallError::TooLarge)
    } else {
        Ok(())
    }
}

pub fn validate_manifest_json(raw: &str) -> Result<PluginManifestV1, InstallError> {
    let m: PluginManifestV1 =
        serde_json::from_str(raw).map_err(|_| InstallError::InvalidManifest("json"))?;
    if m.schema_version != 1 {
        return Err(InstallError::InvalidManifest("schemaVersion"));
    }
    if m.id.is_empty() || m.name.is_empty() || m.version.is_empty() {
        return Err(InstallError::InvalidManifest("required fields"));
    }
    if m.runtime != "worker" && m.runtime != "iframe" {
        return Err(InstallError::InvalidManifest("runtime"));
    }
    validate_entry_path(&m.entry)?;
    Ok(m)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_path_traversal() {
        assert_eq!(
            validate_entry_path("../evil.js"),
            Err(InstallError::PathTraversal)
        );
        assert_eq!(
            validate_entry_path("foo/../../etc/passwd"),
            Err(InstallError::PathTraversal)
        );
    }

    #[test]
    fn accepts_relative_entry() {
        assert_eq!(validate_entry_path("index.js"), Ok(()));
        assert_eq!(validate_entry_path("dist/worker.js"), Ok(()));
    }

    #[test]
    fn package_size_limit() {
        assert!(validate_package_size(100).is_ok());
        assert_eq!(
            validate_package_size(MAX_PACKAGE_BYTES + 1),
            Err(InstallError::TooLarge)
        );
    }

    #[test]
    fn manifest_ok() {
        let raw = r#"{
          "schemaVersion": 1,
          "id": "base64-worker",
          "name": "Base64",
          "version": "1.0.0",
          "runtime": "worker",
          "entry": "index.js"
        }"#;
        let m = validate_manifest_json(raw).unwrap();
        assert_eq!(m.id, "base64-worker");
    }

    #[test]
    fn manifest_rejects_traversal_entry() {
        let raw = r#"{
          "schemaVersion": 1,
          "id": "x",
          "name": "x",
          "version": "1.0.0",
          "runtime": "worker",
          "entry": "../x.js"
        }"#;
        assert!(validate_manifest_json(raw).is_err());
    }
}
