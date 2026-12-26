#![cfg(windows)]

use hbb_common::log;
use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use sha2::{Digest, Sha256};
use std::ffi::OsString;
use std::io::Cursor;
use std::net::IpAddr;
use std::os::windows::ffi::OsStringExt;
use std::path::PathBuf;
use std::sync::Once;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const MAX_RAW_WALLPAPER_BYTES: u64 = 32 * 1024 * 1024;
const MAX_UPLOAD_JPEG_BYTES: usize = 240 * 1024;
const CHECK_INTERVAL_SECS: u64 = 60;

static START_ONCE: Once = Once::new();

pub fn start_wallpaper_sync_worker() {
    START_ONCE.call_once(|| {
        std::thread::Builder::new()
            .name("wallpaper-sync".to_string())
            .spawn(|| {
                // Short delay so IPC/config ID and network options are ready on startup.
                std::thread::sleep(Duration::from_secs(3));
                let mut last_hash = load_cached_hash().unwrap_or_default();
                loop {
                    if let Err(e) = sync_once(&mut last_hash) {
                        log::debug!("wallpaper_sync tick skipped/failed: {}", e);
                    }
                    std::thread::sleep(Duration::from_secs(CHECK_INTERVAL_SECS));
                }
            })
            .ok();
    });
}

/// Computes the deterministic anonymous 64-char hex device key matching Android/Desktop clients:
/// `sha256("rustdesk-wp-v1:" + sanitized_id)`.
pub fn device_key_for_id(raw_id: &str) -> String {
    let clean: String = raw_id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    let mut hasher = Sha256::new();
    hasher.update(b"rustdesk-wp-v1:");
    hasher.update(clean.as_bytes());
    hex::encode(hasher.finalize())
}

/// Derives the per-relay-server HMAC key from the user's configured RustDesk relay key
/// (`id_ed25519.pub` entered in Settings -> Network -> Key).
/// Returns `None` when no relay key is configured so unauthenticated uploads are never sent.
pub fn derive_hmac_secret(relay_key: &str) -> Option<String> {
    let trimmed = relay_key.trim();
    if trimmed.is_empty() {
        return None;
    }
    let mut hasher = Sha256::new();
    hasher.update(b"rustdesk-wp-hmac-v1:");
    hasher.update(trimmed.as_bytes());
    Some(hex::encode(hasher.finalize()))
}

fn is_ip_literal(host: &str) -> bool {
    let bare = host.trim_start_matches('[').trim_end_matches(']');
    bare.parse::<IpAddr>().is_ok()
}

fn extract_host_or_origin(raw: &str) -> Option<(Option<String>, String)> {
    let first = raw
        .split(|c| c == ',' || c == ';')
        .map(|s| s.trim())
        .find(|s| !s.is_empty())?;

    let lower = first.to_ascii_lowercase();
    if lower.starts_with("https://") || lower.starts_with("http://") {
        let idx = first.find("://")?;
        let scheme = lower[..idx].to_string();
        let rest = &first[idx + 3..];
        let authority = rest.split('/').next().unwrap_or("").trim();
        if authority.is_empty() {
            return None;
        }
        return Some((Some(scheme), authority.to_string()));
    }

    let without_path = first.split('/').next().unwrap_or("").trim();
    if without_path.is_empty() {
        return None;
    }

    // Handle bracketed IPv6: `[2001:db8::1]` or `[2001:db8::1]:21117`
    if let Some(after_open) = without_path.strip_prefix('[') {
        let close_idx = after_open.find(']')?;
        let ipv6 = after_open[..close_idx].trim();
        if ipv6.is_empty() {
            return None;
        }
        return Some((None, format!("[{}]", ipv6)));
    }

    // Bare IPv6 without brackets (contains multiple colons)
    if without_path.matches(':').count() > 1 {
        if without_path.parse::<IpAddr>().is_ok() {
            return Some((None, format!("[{}]", without_path)));
        }
        return None;
    }

    // Strip optional `:port` (e.g. `1.2.3.4:21117` or `relay.example.com:21116`)
    let host = match without_path.rsplit_once(':') {
        Some((h, port)) if !h.is_empty() && port.chars().all(|c| c.is_ascii_digit()) => h.trim(),
        _ => without_path,
    };
    if host.is_empty() {
        return None;
    }
    Some((None, host.to_string()))
}

/// Resolves candidate wallpaper upload URLs strictly from the user's configured
/// self-hosted relay server (`relay-server`, falling back to `custom-rendezvous-server`).
/// Returns an empty vector when no self-hosted server is configured (public RustDesk servers).
pub fn resolve_wallpaper_upload_urls(relay_server: &str, id_server: &str) -> Vec<String> {
    let primary = if !relay_server.trim().is_empty() {
        relay_server
    } else {
        id_server
    };
    let (explicit_scheme, host) = match extract_host_or_origin(primary) {
        Some(v) => v,
        None => return Vec::new(),
    };

    if let Some(scheme) = explicit_scheme {
        return vec![format!("{}://{}/rustdesk-wallpapers/upload", scheme, host)];
    }

    if is_ip_literal(&host) {
        vec![format!("http://{}/rustdesk-wallpapers/upload", host)]
    } else {
        vec![
            format!("https://{}/rustdesk-wallpapers/upload", host),
            format!("http://{}/rustdesk-wallpapers/upload", host),
        ]
    }
}

/// Pure RFC 2104 HMAC-SHA256 using already-present `sha2` crate.
pub fn hmac_sha256_hex(key: &[u8], msg: &[u8]) -> String {
    const BLOCK_LEN: usize = 64;
    let mut k_block = [0u8; BLOCK_LEN];
    if key.len() > BLOCK_LEN {
        let digest = Sha256::digest(key);
        k_block[..digest.len()].copy_from_slice(&digest);
    } else {
        k_block[..key.len()].copy_from_slice(key);
    }

    let mut o_key_pad = [0x5cu8; BLOCK_LEN];
    let mut i_key_pad = [0x36u8; BLOCK_LEN];
    for i in 0..BLOCK_LEN {
        o_key_pad[i] ^= k_block[i];
        i_key_pad[i] ^= k_block[i];
    }

    let mut inner = Sha256::new();
    inner.update(&i_key_pad);
    inner.update(msg);
    let inner_hash = inner.finalize();

    let mut outer = Sha256::new();
    outer.update(&o_key_pad);
    outer.update(&inner_hash);
    hex::encode(outer.finalize())
}

fn cache_state_path() -> Option<PathBuf> {
    let base = std::env::var_os("LOCALAPPDATA")
        .or_else(|| std::env::var_os("TEMP"))?;
    Some(PathBuf::from(base).join("RustDesk").join("wallpaper_sync_v1.hash"))
}

fn load_cached_hash() -> Option<String> {
    let p = cache_state_path()?;
    let s = std::fs::read_to_string(p).ok()?;
    let trimmed = s.trim().to_string();
    if trimmed.is_empty() { None } else { Some(trimmed) }
}

fn save_cached_hash(hash: &str) {
    if let Some(p) = cache_state_path() {
        if let Some(parent) = p.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let _ = std::fs::write(p, hash);
    }
}

fn get_spi_wallpaper_path() -> Option<PathBuf> {
    use winapi::um::winuser::{SystemParametersInfoW, SPI_GETDESKWALLPAPER};

    let mut buf = vec![0u16; 1024];
    let ok = unsafe {
        SystemParametersInfoW(
            SPI_GETDESKWALLPAPER,
            buf.len() as u32,
            buf.as_mut_ptr() as *mut _,
            0,
        )
    };
    if ok == 0 {
        return None;
    }
    let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    if len == 0 {
        return None;
    }
    let os_str = OsString::from_wide(&buf[..len]);
    let p = PathBuf::from(os_str);
    if p.exists() { Some(p) } else { None }
}

fn get_transcoded_wallpaper_path() -> Option<PathBuf> {
    let appdata = std::env::var_os("APPDATA")?;
    let p = PathBuf::from(appdata)
        .join("Microsoft")
        .join("Windows")
        .join("Themes")
        .join("TranscodedWallpaper");
    if p.exists() { Some(p) } else { None }
}

fn candidate_wallpaper_paths() -> Vec<PathBuf> {
    let mut out = Vec::new();
    // TranscodedWallpaper reflects what Windows actually renders (including
    // Spotlight, slideshows, and moved source files); also include SPI path.
    if let Some(p) = get_spi_wallpaper_path() {
        out.push(p);
    }
    if let Some(p) = get_transcoded_wallpaper_path() {
        if !out.iter().any(|existing| existing == &p) {
            out.push(p);
        }
    }
    out
}

pub fn compress_wallpaper_to_jpeg(raw_bytes: &[u8]) -> Result<Vec<u8>, String> {
    let img = image::load_from_memory(raw_bytes).map_err(|e| format!("decode failed: {}", e))?;
    for &(max_w, max_h, quality) in &[(640u32, 360u32, 80u8), (480u32, 270u32, 65u8)] {
        let resized = if img.width() > max_w || img.height() > max_h {
            img.resize(max_w, max_h, FilterType::Triangle)
        } else {
            img.clone()
        };
        let rgb = resized.to_rgb8();
        let mut out = Vec::with_capacity(32 * 1024);
        let mut encoder = JpegEncoder::new_with_quality(Cursor::new(&mut out), quality);
        encoder
            .encode(
                rgb.as_raw(),
                rgb.width(),
                rgb.height(),
                image::ColorType::Rgb8,
            )
            .map_err(|e| format!("jpeg encode failed: {}", e))?;
        if out.len() <= MAX_UPLOAD_JPEG_BYTES && out.len() >= 256 {
            return Ok(out);
        }
    }
    Err("compressed wallpaper exceeded size cap".to_string())
}

fn resolve_local_id() -> String {
    let mut id = crate::ipc::get_id().replace(' ', "").trim().to_string();
    if id.is_empty() || id == "-" {
        id = hbb_common::config::Config::get_id()
            .replace(' ', "")
            .trim()
            .to_string();
    }
    id
}

fn resolve_network_option(key: &str) -> String {
    let v = crate::ui_interface::get_option(key);
    let trimmed = v.trim();
    if !trimmed.is_empty() {
        return trimmed.to_string();
    }
    hbb_common::config::Config::get_option(key).trim().to_string()
}

pub fn sync_once(last_hash: &mut String) -> Result<bool, String> {
    let relay_server = resolve_network_option("relay-server");
    let id_server = resolve_network_option("custom-rendezvous-server");
    let upload_urls = resolve_wallpaper_upload_urls(&relay_server, &id_server);
    if upload_urls.is_empty() {
        return Ok(false);
    }

    let relay_key = resolve_network_option("key");
    let hmac_secret = match derive_hmac_secret(&relay_key) {
        Some(s) => s,
        None => return Ok(false),
    };

    let my_id = resolve_local_id();
    if my_id.is_empty() || my_id == "-" {
        return Err("local device id not ready".to_string());
    }

    let paths = candidate_wallpaper_paths();
    if paths.is_empty() {
        return Err("no system wallpaper path found".to_string());
    }

    let mut chosen_raw: Option<Vec<u8>> = None;
    for path in paths {
        let meta = match std::fs::metadata(&path) {
            Ok(m) => m,
            Err(_) => continue,
        };
        if !meta.is_file() || meta.len() == 0 || meta.len() > MAX_RAW_WALLPAPER_BYTES {
            continue;
        }
        if let Ok(bytes) = std::fs::read(&path) {
            if !bytes.is_empty() {
                chosen_raw = Some(bytes);
                break;
            }
        }
    }

    let raw = chosen_raw.ok_or_else(|| "failed to read wallpaper file".to_string())?;
    let mut h = Sha256::new();
    h.update(upload_urls[0].as_bytes());
    h.update(b":");
    h.update(hmac_secret.as_bytes());
    h.update(b":");
    h.update(my_id.as_bytes());
    h.update(b":");
    h.update(&raw);
    let state_hash = hex::encode(h.finalize());

    if *last_hash == state_hash {
        return Ok(false);
    }

    let jpeg = compress_wallpaper_to_jpeg(&raw)?;
    let device_key = device_key_for_id(&my_id);
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|e| e.to_string())?
        .as_secs();
    let body_sha = hex::encode(Sha256::digest(&jpeg));
    let sign_payload = format!("{}:{}:{}", device_key, ts, body_sha);
    let sig = hmac_sha256_hex(hmac_secret.as_bytes(), sign_payload.as_bytes());

    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(12))
        .build()
        .map_err(|e| format!("http client init failed: {}", e))?;

    let mut last_err = String::new();
    for upload_url in &upload_urls {
        match client
            .post(upload_url)
            .header("Content-Type", "image/jpeg")
            .header("X-Device-Key", &device_key)
            .header("X-Timestamp", ts.to_string())
            .header("X-Wallpaper-Sig", &sig)
            .body(jpeg.clone())
            .send()
        {
            Ok(resp) if resp.status().is_success() => {
                log::info!(
                    "Synced Windows desktop wallpaper to {} for id={} key={}.. ({} bytes)",
                    upload_url,
                    my_id,
                    &device_key[..12],
                    raw.len()
                );
                *last_hash = state_hash.clone();
                save_cached_hash(&state_hash);
                return Ok(true);
            }
            Ok(resp) => {
                last_err = format!("{} -> HTTP {}", upload_url, resp.status());
            }
            Err(e) => {
                last_err = format!("{} -> {}", upload_url, e);
            }
        }
    }

    Err(format!("upload failed: {}", last_err))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_hmac_sha256_rfc4231_case2() {
        let got = hmac_sha256_hex(b"Jefe", b"what do ya want for nothing?");
        assert_eq!(
            got,
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        );
    }

    #[test]
    fn test_device_key_strips_spaces_and_matches_sha256() {
        assert_eq!(device_key_for_id("123 456 789"), device_key_for_id("123456789"));
        assert_eq!(device_key_for_id("123456789").len(), 64);
    }

    #[test]
    fn test_resolve_wallpaper_upload_urls_by_user_relay() {
        assert!(resolve_wallpaper_upload_urls("", "").is_empty());
        assert_eq!(
            resolve_wallpaper_upload_urls("198.51.100.10:21117", "203.0.113.5:21116"),
            vec!["http://198.51.100.10/rustdesk-wallpapers/upload"]
        );
        assert_eq!(
            resolve_wallpaper_upload_urls("", "relay.example.com:21116"),
            vec![
                "https://relay.example.com/rustdesk-wallpapers/upload",
                "http://relay.example.com/rustdesk-wallpapers/upload",
            ]
        );
        assert_eq!(
            resolve_wallpaper_upload_urls("[2001:db8::1]:21117", ""),
            vec!["http://[2001:db8::1]/rustdesk-wallpapers/upload"]
        );
        assert_eq!(
            resolve_wallpaper_upload_urls("https://wp.example.com:8443/custom", ""),
            vec!["https://wp.example.com:8443/rustdesk-wallpapers/upload"]
        );
    }

    #[test]
    fn test_derive_hmac_secret_is_deterministic_and_requires_key() {
        assert!(derive_hmac_secret("").is_none());
        assert!(derive_hmac_secret("   ").is_none());
        let s1 = derive_hmac_secret("my-relay-pubkey==").unwrap();
        let s2 = derive_hmac_secret("  my-relay-pubkey== \n").unwrap();
        assert_eq!(s1, s2);
        assert_eq!(s1.len(), 64);
    }

    #[test]
    fn test_compress_wallpaper_resizes_and_outputs_valid_jpeg() {
        let img = image::RgbImage::from_fn(1920, 1080, |x, y| {
            image::Rgb([(x % 256) as u8, (y % 256) as u8, 128])
        });
        let mut png_bytes = Vec::new();
        image::DynamicImage::ImageRgb8(img)
            .write_to(&mut Cursor::new(&mut png_bytes), image::ImageOutputFormat::Png)
            .unwrap();

        let jpg = compress_wallpaper_to_jpeg(&png_bytes).unwrap();
        assert!(jpg.starts_with(&[0xFF, 0xD8, 0xFF]));
        assert!(jpg.len() <= MAX_UPLOAD_JPEG_BYTES);
    }
}
