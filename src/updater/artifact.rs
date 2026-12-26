use crate::{
    common::{display_version_from_release_id, release_id_from_update_url},
    hbbs_http::create_http_client_with_url_strict,
    update_metadata::{
        CustomUpdateMetadataRequirements, UpdateArtifactQuery, UpdateMetadataRequirements,
        VerifiedUpdateArtifact,
    },
};
use hbb_common::{bail, ResultType};
use std::{
    io::Read,
    path::{Component, Path, PathBuf},
    sync::Mutex,
    time::Duration,
};

const UPDATE_SIDECAR_HTTP_REQUEST_TIMEOUT: Duration = Duration::from_secs(30);
const UPDATE_METADATA_SIDECAR_MAX_BYTES: u64 = 1024 * 1024;
/// Optional compile-time self-hosted update feed URL (must end with `/`).
/// Set `RUSTDESK_CUSTOM_UPDATE_BASE_URL=https://updates.example.com/rustdesk-updates/` when building.
pub(crate) const CUSTOM_UPDATE_BASE_URL: &str =
    match option_env!("RUSTDESK_CUSTOM_UPDATE_BASE_URL") {
        Some(url) => url,
        None => "",
    };

lazy_static::lazy_static! {
    static ref VERIFIED_UPDATE_ARTIFACT: Mutex<Option<VerifiedUpdateArtifact>> = Mutex::new(None);
}

#[cfg(target_os = "android")]
lazy_static::lazy_static! {
    static ref ANDROID_UPDATE_DIRECTORY: Mutex<Option<PathBuf>> = Mutex::new(None);
}

#[cfg(target_os = "android")]
pub fn set_android_update_directory(path: &str) -> ResultType<()> {
    let directory = PathBuf::from(path).canonicalize()?;
    if !directory.is_dir() {
        bail!("Android update directory is not a directory");
    }
    *ANDROID_UPDATE_DIRECTORY.lock().unwrap() = Some(directory);
    Ok(())
}

pub(crate) fn current_update_platform() -> &'static str {
    #[cfg(target_os = "android")]
    {
        "android"
    }
    #[cfg(target_os = "windows")]
    {
        "windows"
    }
    #[cfg(target_os = "macos")]
    {
        "macos"
    }
    #[cfg(not(any(target_os = "android", target_os = "windows", target_os = "macos")))]
    {
        std::env::consts::OS
    }
}

pub(crate) fn current_update_arch() -> &'static str {
    #[cfg(all(target_os = "android", target_arch = "aarch64"))]
    {
        "arm64-v8a"
    }
    #[cfg(all(target_os = "android", target_arch = "arm"))]
    {
        "armeabi-v7a"
    }
    #[cfg(all(target_os = "android", target_arch = "x86_64"))]
    {
        "x86_64"
    }
    #[cfg(all(target_os = "android", target_arch = "x86"))]
    {
        "x86"
    }
    #[cfg(all(target_os = "windows", not(feature = "flutter")))]
    {
        "x86"
    }
    #[cfg(all(not(target_os = "android"), not(all(target_os = "windows", not(feature = "flutter")))))]
    {
        std::env::consts::ARCH
    }
}

pub(crate) fn current_update_format(update_msi: bool) -> &'static str {
    #[cfg(any(
        not(target_os = "windows"),
        all(target_os = "windows", not(feature = "flutter"))
    ))]
    let _ = update_msi;
    #[cfg(target_os = "android")]
    {
        "apk"
    }
    #[cfg(all(target_os = "windows", feature = "flutter"))]
    {
        if update_msi {
            return "msi";
        }
        "exe"
    }
    #[cfg(all(target_os = "windows", not(feature = "flutter")))]
    {
        "exe"
    }
    #[cfg(target_os = "macos")]
    {
        "dmg"
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos", target_os = "android")))]
    {
        "unknown"
    }
}

pub fn current_update_artifact_query(update_msi: bool) -> UpdateArtifactQuery<'static> {
    UpdateArtifactQuery {
        platform: current_update_platform(),
        arch: current_update_arch(),
        format: current_update_format(update_msi),
    }
}

pub fn verified_update_artifact_for_release_page_url(
    release_page_url: &str,
    query: UpdateArtifactQuery<'_>,
) -> ResultType<VerifiedUpdateArtifact> {
    #[cfg(any(target_os = "windows", target_os = "android"))]
    {
        let artifact = verified_custom_update_artifact(query)?
            .ok_or_else(|| hbb_common::anyhow::anyhow!("No newer version available"))?;
        if release_page_url != format!("{CUSTOM_UPDATE_BASE_URL}releases/{}/", artifact.version) {
            bail!("The release changed. Check for updates again.");
        }
        return Ok(artifact);
    }
    #[cfg(not(any(target_os = "windows", target_os = "android")))]
    {
    let artifact = verified_update_artifact_from_release_page_url(release_page_url, &query)?;
    *VERIFIED_UPDATE_ARTIFACT.lock().unwrap() = Some(artifact.clone());
    Ok(artifact)
    }
}

fn version_parts(version: &str) -> ResultType<[u16; 3]> {
    let mut parts = version.split('.');
    let mut values = [0; 3];
    for value in &mut values {
        let part = parts.next().unwrap_or_default();
        *value = part.parse::<u16>()?;
        if part != value.to_string() { bail!("Invalid version"); }
    }
    if parts.next().is_some() { bail!("Invalid version"); }
    Ok(values)
}

pub fn verified_custom_update_artifact(
    artifact_query: UpdateArtifactQuery<'_>,
) -> ResultType<Option<VerifiedUpdateArtifact>> {
    if CUSTOM_UPDATE_BASE_URL.is_empty() {
        return Ok(None);
    }
    let metadata_url = format!("{CUSTOM_UPDATE_BASE_URL}latest.json");
    let signature_url = format!("{metadata_url}.sig");
    let metadata_bytes = fetch_update_sidecar_bytes(&metadata_url)?;
    let signature_bytes = fetch_update_sidecar_bytes(&signature_url)?;
    let latest: CustomLatestVersion = serde_json::from_slice(&metadata_bytes)?;
    let platform_prefix = format!("{CUSTOM_UPDATE_BASE_URL}releases/{}/", latest.version);
    let requirements = CustomUpdateMetadataRequirements {
        expected_version: latest.version.as_str(),
        expected_release_id: latest.release_id.as_str(),
        expected_artifact_url_prefix: platform_prefix.as_str(),
        artifact: artifact_query,
    };
    let artifact = crate::update_metadata::verify_custom_update_metadata(
        &metadata_bytes,
        &signature_bytes,
        requirements,
    )?;
    if latest.release_id != artifact.version || artifact.size == 0 || !artifact.url.ends_with(&format!(".{}", artifact_query.format)) {
        bail!("Invalid update release or package");
    }
    if version_parts(&artifact.version)? <= version_parts(crate::VERSION)? {
        return Ok(None);
    }
    *VERIFIED_UPDATE_ARTIFACT.lock().unwrap() = Some(artifact.clone());
    Ok(Some(artifact))
}

#[derive(serde_derive::Deserialize)]
struct CustomLatestVersion {
    version: String,
    release_id: String,
}

pub fn verified_update_artifact_for_download_url(
    download_url: &str,
) -> ResultType<VerifiedUpdateArtifact> {
    VERIFIED_UPDATE_ARTIFACT
        .lock()
        .unwrap()
        .as_ref()
        .filter(|artifact| artifact.url == download_url)
        .cloned()
        .ok_or_else(|| hbb_common::anyhow::anyhow!("update artifact was not verified"))
}

pub fn verify_downloaded_update_artifact(download_url: &str, file_path: &Path) -> ResultType<()> {
    let artifact = verified_update_artifact_for_download_url(download_url)?;
    let file_name = file_path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| hbb_common::anyhow::anyhow!("update file name is invalid"))?;
    if Some(file_name) != artifact.url.rsplit('/').next() {
        bail!("downloaded update file name mismatch");
    }
    let metadata = std::fs::symlink_metadata(file_path)?;
    if !metadata.file_type().is_file() || metadata.len() != artifact.size {
        bail!("downloaded update file type or size mismatch");
    }
    let mut file = std::fs::File::open(file_path)?;
    let actual_sha256 = crate::update_hash::sha256_reader_hex(&mut file)?;
    if !actual_sha256.eq_ignore_ascii_case(&artifact.sha256) {
        bail!("downloaded update file SHA-256 mismatch");
    }
    Ok(())
}

pub(super) fn verified_update_artifact_from_release_page_url(
    update_url: &str,
    query: &UpdateArtifactQuery<'_>,
) -> ResultType<VerifiedUpdateArtifact> {
    let release_id = release_id_from_update_url(update_url)?;
    let display_version = display_version_from_release_id(&release_id)?;
    let expected_artifact_url_prefix =
        format!("https://github.com/rustdesk/rustdesk/releases/download/{release_id}/");
    let metadata_url = format!("{expected_artifact_url_prefix}rustdesk-update.json");
    let signature_url = format!("{metadata_url}.sig");
    let metadata_bytes = fetch_update_sidecar_bytes(&metadata_url)?;
    let signature_bytes = fetch_update_sidecar_bytes(&signature_url)?;
    let requirements = UpdateMetadataRequirements {
        expected_version: display_version.as_str(),
        expected_release_id: release_id.as_str(),
        expected_artifact_url_prefix: expected_artifact_url_prefix.as_str(),
        artifact: *query,
    };
    crate::update_metadata::verify_update_metadata(&metadata_bytes, &signature_bytes, requirements)
}

fn fetch_update_sidecar_bytes(url: &str) -> ResultType<Vec<u8>> {
    let client = create_http_client_with_url_strict(url)?;
    let mut response = client
        .get(url)
        .timeout(UPDATE_SIDECAR_HTTP_REQUEST_TIMEOUT)
        .send()?;
    if !response.status().is_success() {
        bail!(
            "Failed to download update metadata sidecar: {}",
            response.status()
        );
    }
    read_limited_response_bytes(
        &mut response,
        UPDATE_METADATA_SIDECAR_MAX_BYTES,
        "Update metadata sidecar",
    )
}

fn read_limited_response_bytes<R: Read>(
    reader: &mut R,
    limit: u64,
    what: &str,
) -> ResultType<Vec<u8>> {
    let mut limited_reader = reader.take(limit.saturating_add(1));
    let mut bytes = Vec::new();
    limited_reader.read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        bail!("{what} exceeds maximum allowed size of {limit} bytes");
    }
    Ok(bytes)
}

pub fn get_update_download_file_from_url(url: &str) -> Option<PathBuf> {
    let parsed = url::Url::parse(url).ok()?;
    // Check the raw prefix before Url normalizes default ports.
    if !(url.starts_with("https://github.com/")
        || (!CUSTOM_UPDATE_BASE_URL.is_empty() && url.starts_with(CUSTOM_UPDATE_BASE_URL)))
        || parsed.scheme() != "https"
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.port().is_some()
        || parsed.query().is_some()
        || parsed.fragment().is_some()
    {
        return None;
    }

    let mut segments = parsed.path_segments()?;
    let filename = if !CUSTOM_UPDATE_BASE_URL.is_empty() && url.starts_with(CUSTOM_UPDATE_BASE_URL) {
        let rest = url.strip_prefix(CUSTOM_UPDATE_BASE_URL)?.strip_prefix("releases/")?;
        let (version, name) = rest.split_once('/')?;
        version_parts(version).ok()?;
        if !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
        {
            return None;
        }
        if segments.next_back()? != name {
            return None;
        }
        name
    } else {
        if parsed.host_str() != Some("github.com") {
            return None;
        }
        let owner = segments.next()?;
        let repo = segments.next()?;
        let releases = segments.next()?;
        let download = segments.next()?;
        let tag = segments.next()?;
        if owner != "rustdesk"
            || repo != "rustdesk"
            || releases != "releases"
            || download != "download"
            || tag.is_empty()
            || segments.clone().count() != 1
        {
            return None;
        }
        segments.next()?
    };

    if !is_plain_update_filename(filename) {
        return None;
    }

    #[cfg(target_os = "android")]
    if !CUSTOM_UPDATE_BASE_URL.is_empty() && url.starts_with(CUSTOM_UPDATE_BASE_URL) {
        let root = ANDROID_UPDATE_DIRECTORY.lock().unwrap().clone()?;
        std::fs::create_dir_all(&root).ok()?;
        return Some(root.join(filename));
    }
    Some(std::env::temp_dir().join(filename))
}

fn is_plain_update_filename(filename: &str) -> bool {
    if filename.is_empty()
        || filename.contains('/')
        || filename.contains('\\')
        || filename.contains(':')
    {
        return false;
    }

    let mut components = Path::new(filename).components();
    matches!(
        components.next(),
        Some(Component::Normal(name)) if name.to_str() == Some(filename)
    ) && components.next().is_none()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn release_order_is_numeric_and_canonical() {
        assert!(version_parts("1.6.0").unwrap() > version_parts("1.5.100").unwrap());
        for invalid in ["1.5", "1.05.6", "1.5.6.1", "v1.5.6", "1.5.6-beta"] {
            assert!(version_parts(invalid).is_err());
        }
    }

    #[test]
    fn update_download_file_accepts_expected_github_asset_urls() {
        let file = get_update_download_file_from_url(
            "https://github.com/rustdesk/rustdesk/releases/download/1.4.0/rustdesk-1.4.0-x86_64.dmg",
        )
        .expect("valid GitHub release asset URL");

        assert_eq!(
            file.file_name().and_then(|name| name.to_str()),
            Some("rustdesk-1.4.0-x86_64.dmg")
        );
    }

    #[test]
    fn update_download_file_accepts_only_custom_release_assets() {
        if CUSTOM_UPDATE_BASE_URL.is_empty() {
            return;
        }
        let file = get_update_download_file_from_url(
            "https://updates.example.com/rustdesk-updates/releases/1.5.7/rustdesk-1.5.7-arm64.apk",
        )
        .expect("valid custom update asset URL");
        assert_eq!(
            file.file_name().and_then(|name| name.to_str()),
            Some("rustdesk-1.5.7-arm64.apk")
        );
        for url in [
            "http://updates.example.com/rustdesk-updates/releases/1.5.7/app.apk",
            "https://updates.example.com:443/rustdesk-updates/releases/1.5.7/app.apk",
            "https://updates.example.com/rustdesk-updates/releases/latest/app.apk",
            "https://updates.example.com/rustdesk-updates/releases/1.5.7/nested/app.apk",
            "https://example.com/rustdesk-updates/releases/1.5.7/app.apk",
        ] {
            assert!(get_update_download_file_from_url(url).is_none(), "{url}");
        }
    }

    #[test]
    fn update_download_file_rejects_untrusted_or_malformed_urls() {
        for url in [
            "http://github.com/rustdesk/rustdesk/releases/download/1/rustdesk.exe",
            "https://example.com/rustdesk.exe",
            "https://github.com/other/project/releases/download/1/rustdesk.exe",
            "https://github.com/rustdesk/rustdesk/releases/download/1/",
            "https://github.com/rustdesk/rustdesk/releases/download/1/nested/rustdesk.exe",
            "https://github.com/rustdesk/rustdesk/releases/download/1/C:rustdesk.exe",
            "https://user@github.com/rustdesk/rustdesk/releases/download/1/rustdesk.exe",
            "https://github.com:443/rustdesk/rustdesk/releases/download/1/rustdesk.exe",
            "https://github.com/rustdesk/rustdesk/releases/download/1/rustdesk.exe?download=1",
            "https://github.com/rustdesk/rustdesk/releases/download/1/rustdesk.exe#download",
            "not a url",
        ] {
            assert!(get_update_download_file_from_url(url).is_none(), "{url}");
        }
    }
}
