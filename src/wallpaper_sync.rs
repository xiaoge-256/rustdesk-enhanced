#![cfg(windows)]

use hbb_common::log;
use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use sha2::{Digest, Sha256};
use std::ffi::OsString;
use std::io::Cursor;
use std::os::windows::ffi::OsStringExt;
use std::path::PathBuf;
use std::sync::Once;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// Optional compile-time configuration for self-hosted wallpaper sync.
/// Set `RUSTDESK_WALLPAPER_UPLOAD_URL` and `RUSTDESK_WALLPAPER_HMAC_SECRET` at build time
/// to enable automatic wallpaper upload. When unset, background sync is a clean no-op.
const WALLPAPER_UPLOAD_URL: Option<&str> = option_env!("RUSTDESK_WALLPAPER_UPLOAD_URL");
const WALLPAPER_SHARED_SECRET: Option<&str> = option_env!("RUSTDESK_WALLPAPER_HMAC_SECRET");
const MAX_RAW_WALLPAPER_BYTES: u64 = 32 * 1024 * 1024;
const MAX_UPLOAD_JPEG_BYTES: usize = 240 * 1024;
const CHECK_INTERVAL_SECS: u64 = 60;

static START_ONCE: Once = Once::new();

pub fn start_wallpaper_sync_worker() {
    START_ONCE.call_once(|| {
        std::thread::Builder::new()
            .name("wallpaper-sync".to_string())
            .spawn(|| {
                // Short delay so IPC/config ID is ready on startup.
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

/// Computes the deterministic anonymous 64-char hex device key matching Android client:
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

pub fn sync_once(last_hash: &mut String) -> Result<bool, String> {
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
    let sig = hmac_sha256_hex(WALLPAPER_SHARED_SECRET, sign_payload.as_bytes());

    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| format!("http client init failed: {}", e))?;

    let resp = client
        .post(upload_url)
        .header("Content-Type", "image/jpeg")
        .header("X-Device-Key", &device_key)
        .header("X-Timestamp", ts.to_string())
        .header("X-Wallpaper-Sig", &sig)
        .body(jpeg)
        .send()
        .map_err(|e| format!("upload request failed: {}", e))?;

    if !resp.status().is_success() {
        return Err(format!("upload HTTP {}", resp.status()));
    }

    log::info!(
        "Synced Windows desktop wallpaper for id={} key={}.. ({} bytes)",
        my_id,
        &device_key[..12],
        raw.len()
    );
    *last_hash = state_hash.clone();
    save_cached_hash(&state_hash);
    Ok(true)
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
        assert!(jpg.len() < MAX_UPLOAD_JPEG_BYTES);
        let decoded = image::load_from_memory(&jpg).unwrap();
        assert!(decoded.width() <= 640);
        assert!(decoded.height() <= 360);
    }
}
