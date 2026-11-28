//! Anisette servers: the list, ping, automatic choice.

use std::time::{Duration, Instant};

use anyhow::{Result, bail};
use isideload::anisette::{AnisetteClientInfo, remote_v3::RemoteV3AnisetteProvider};

use crate::store::SharedSecrets;
use crate::util::RcExt;

pub const DEFAULT: &str = "https://mac-ani.jkcoxson.com";

/// (url, description)
pub const KNOWN: &[(&str, &str)] = &[
    ("https://mac-ani.jkcoxson.com", "jkcoxson (default, fast and stable)"),
    ("https://ani.iloader.app", "iloader"),
    ("https://new.ani.sidestore.io", "SideStore"),
    ("https://ani3.stikstore.app", "StikStore"),
];

pub fn normalize(url: &str) -> String {
    let u = url.trim().trim_end_matches('/');
    if u.starts_with("http://") || u.starts_with("https://") {
        u.to_string()
    } else {
        format!("https://{u}")
    }
}

/// Round-trip time in ms, or the error text.
pub async fn ping(url: &str) -> std::result::Result<u128, String> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(8))
        .build()
        .map_err(|e| e.to_string())?;
    let start = Instant::now();
    // v3 servers answer /v3/client_info with a small JSON document
    let r = client
        .get(format!("{}/v3/client_info", normalize(url)))
        .send()
        .await
        .map_err(|e| {
            let s = e.to_string();
            if e.is_timeout() { "timeout".into() } else { s }
        })?;
    let ms = start.elapsed().as_millis();
    if r.status().is_success() {
        Ok(ms)
    } else {
        Err(format!("HTTP {}", r.status().as_u16()))
    }
}

/// Ping every known server at once and return the fastest working one.
pub async fn pick_fastest() -> Result<String> {
    let futs = KNOWN.iter().map(|(u, _)| async move { (u.to_string(), ping(u).await) });
    let results = futures::future::join_all(futs).await;
    let best = results
        .into_iter()
        .filter_map(|(u, r)| r.ok().map(|ms| (u, ms)))
        .min_by_key(|(_, ms)| *ms);
    match best {
        Some((u, ms)) => {
            crate::util::say(format!("anisette: {u} ({ms} ms)"));
            Ok(u)
        }
        None => bail!("none of the anisette servers answered; check your internet or pass --anisette <url>"),
    }
}

pub fn provider(url: &str, storage: SharedSecrets) -> Result<RemoteV3AnisetteProvider> {
    Ok(RemoteV3AnisetteProvider::default()
        .rc()?
        .set_serial_number("0".to_string())
        .set_storage(Box::new(storage))
        // same identity iloader presents; some servers don't report it yet
        .set_client_info_override(Some(AnisetteClientInfo {
            client_info: "<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
                .to_string(),
            user_agent: "akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0".to_string(),
        }))
        .set_url(&normalize(url)))
}
