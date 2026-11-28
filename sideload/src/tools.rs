//! Device extras that have nothing to do with signing: developer mode,
//! screenshots, syslog, crash logs, power, icons, home screen layout,
//! battery, location, AFC file access and app Documents backup.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use idevice::IdeviceService;
use idevice::afc::AfcClient;
use idevice::afc::opcode::AfcFopenMode;
use serde_json::{Value, json};

use crate::device::provider;
use crate::util::say;

pub fn pv(v: &plist::Value) -> Value {
    match v {
        plist::Value::String(s) => json!(s),
        plist::Value::Boolean(b) => json!(b),
        plist::Value::Integer(i) => i.as_signed().map(|x| json!(x)).or(i.as_unsigned().map(|x| json!(x))).unwrap_or(Value::Null),
        plist::Value::Real(r) => json!(r),
        plist::Value::Data(d) => json!(format!("<{} bytes>", d.len())),
        plist::Value::Date(d) => json!(crate::util::plist_date(d)),
        plist::Value::Array(a) => Value::Array(a.iter().map(pv).collect()),
        plist::Value::Dictionary(m) => Value::Object(m.iter().map(|(k, v)| (k.clone(), pv(v))).collect()),
        _ => Value::Null,
    }
}

// ------------------------------------------------------------ developer mode

pub async fn devmode(udid: &str, action: &str) -> Result<Value> {
    let p = provider(udid).await?;
    let mut amfi = idevice::amfi::AmfiClient::connect(&p).await?;
    match action {
        "status" => {}
        "reveal" => {
            amfi.reveal_developer_mode_option_in_ui().await?;
            say("Settings > Privacy & Security now shows \"Developer Mode\".");
        }
        "enable" => {
            amfi.enable_developer_mode().await.context(
                "couldn't enable Developer Mode (remove the passcode first, or use: ipasl device devmode reveal and turn it on in Settings)",
            )?;
            say("The phone will restart. After it boots, unlock it and confirm \"Turn On\" when asked.");
        }
        "accept" => {
            amfi.accept_developer_mode().await?;
        }
        other => bail!("unknown action '{other}' (status, reveal, enable, accept)"),
    }
    let mut amfi = idevice::amfi::AmfiClient::connect(&p).await?;
    let on = amfi.get_developer_mode_status().await.unwrap_or(false);
    Ok(json!({ "developer_mode": on }))
}

// ------------------------------------------------------------ screenshot

pub async fn screenshot(udid: &str, out: Option<PathBuf>) -> Result<PathBuf> {
    let p = provider(udid).await?;
    let mut s = idevice::screenshotr::ScreenshotService::connect(&p)
        .await
        .context("screenshot service unavailable. On iOS 17+ it needs the Developer Disk Image mounted (open Xcode once, or use a DDI tool)")?;
    let png = s.take_screenshot().await?;
    let out = out.unwrap_or_else(|| PathBuf::from(format!("screenshot-{}.png", crate::util::now())));
    std::fs::write(&out, png)?;
    Ok(out)
}

// ------------------------------------------------------------ syslog

pub async fn syslog(udid: &str, filter: Option<String>, process: Option<String>, lines: Option<usize>) -> Result<()> {
    let p = provider(udid).await?;
    let mut s = idevice::syslog_relay::SyslogRelayClient::connect(&p).await?;
    let filter = filter.map(|f| f.to_lowercase());
    let mut n = 0usize;
    loop {
        let line = s.next().await?;
        let l = line.trim_end();
        if l.is_empty() {
            continue;
        }
        if let Some(f) = &filter
            && !l.to_lowercase().contains(f)
        {
            continue;
        }
        if let Some(pr) = &process
            && !l.contains(&format!(" {pr}[")) && !l.contains(&format!(" {pr}("))
        {
            continue;
        }
        if crate::util::json_mode() {
            crate::util::event("syslog", json!({ "line": l }));
        } else {
            println!("{l}");
        }
        n += 1;
        if lines.is_some_and(|m| n >= m) {
            return Ok(());
        }
    }
}

// ------------------------------------------------------------ crash logs

async fn crash_client(udid: &str) -> Result<idevice::crashreportcopymobile::CrashReportCopyMobileClient> {
    let p = provider(udid).await?;
    // moves fresh reports into the copy service's folder first
    let _ = idevice::crashreportcopymobile::flush_reports(&p).await;
    Ok(idevice::crashreportcopymobile::CrashReportCopyMobileClient::connect(&p).await?)
}

pub async fn crashes_list(udid: &str, filter: Option<&str>) -> Result<Vec<String>> {
    let mut c = crash_client(udid).await?;
    let mut v: Vec<String> = c
        .ls(None)
        .await?
        .into_iter()
        .filter(|n| n != "." && n != "..")
        .filter(|n| filter.is_none_or(|f| n.to_lowercase().contains(&f.to_lowercase())))
        .collect();
    v.sort();
    Ok(v)
}

pub async fn crashes_pull(udid: &str, filter: Option<&str>, dir: &Path) -> Result<Vec<PathBuf>> {
    let names = crashes_list(udid, filter).await?;
    let mut c = crash_client(udid).await?;
    std::fs::create_dir_all(dir)?;
    let mut out = vec![];
    for n in names {
        if !(n.ends_with(".ips") || n.ends_with(".crash") || n.ends_with(".synced") || n.ends_with(".log")) {
            continue;
        }
        match c.pull(n.clone()).await {
            Ok(b) => {
                let p = dir.join(n.replace(['/', '\\'], "_"));
                std::fs::write(&p, b)?;
                out.push(p);
            }
            Err(e) => say(format!("  skip {n}: {e}")),
        }
    }
    Ok(out)
}

pub async fn crashes_clear(udid: &str, filter: Option<&str>) -> Result<usize> {
    let names = crashes_list(udid, filter).await?;
    let mut c = crash_client(udid).await?;
    let mut n = 0;
    for name in names {
        if c.remove(name).await.is_ok() {
            n += 1;
        }
    }
    Ok(n)
}

// ------------------------------------------------------------ power / diagnostics

pub async fn power(udid: &str, what: &str) -> Result<()> {
    let p = provider(udid).await?;
    let mut d = idevice::diagnostics_relay::DiagnosticsRelayClient::connect(&p).await?;
    match what {
        "restart" => d.restart().await?,
        "shutdown" => d.shutdown().await?,
        "sleep" => d.sleep().await?,
        _ => bail!("unknown power action"),
    }
    let _ = d.goodbye().await;
    Ok(())
}

pub async fn battery(udid: &str) -> Result<Value> {
    let p = provider(udid).await?;
    let mut d = idevice::diagnostics_relay::DiagnosticsRelayClient::connect(&p).await?;
    let g = d.gasguage().await?.unwrap_or_default();
    let mut out = serde_json::Map::new();
    for (k, v) in g.iter() {
        out.insert(k.clone(), pv(v));
    }
    // IORegistry has the real health numbers
    if let Ok(Some(io)) = d.ioregistry(None, Some("AppleSmartBattery"), None).await {
        let io = io.get("IORegistry").and_then(|x| x.as_dictionary()).cloned().unwrap_or(io);
        for k in ["CycleCount", "DesignCapacity", "AppleRawMaxCapacity", "NominalChargeCapacity", "Temperature", "Voltage", "IsCharging"] {
            if let Some(v) = io.get(k) {
                out.insert(k.into(), pv(v));
            }
        }
        let design = io.get("DesignCapacity").and_then(|x| x.as_signed_integer());
        let max = io
            .get("AppleRawMaxCapacity")
            .or_else(|| io.get("NominalChargeCapacity"))
            .and_then(|x| x.as_signed_integer());
        if let (Some(d), Some(m)) = (design, max)
            && d > 0
        {
            out.insert("HealthPercent".into(), json!(((m as f64 / d as f64) * 1000.0).round() / 10.0));
        }
        if let Some(t) = io.get("Temperature").and_then(|x| x.as_signed_integer()) {
            out.insert("TemperatureC".into(), json!(t as f64 / 100.0));
        }
    }
    let _ = d.goodbye().await;
    Ok(Value::Object(out))
}

// ------------------------------------------------------------ springboard

pub async fn icon(udid: &str, bundle_id: &str, out: Option<PathBuf>) -> Result<PathBuf> {
    let p = provider(udid).await?;
    let mut sb = idevice::springboardservices::SpringBoardServicesClient::connect(&p).await?;
    let png = sb.get_icon_pngdata(bundle_id.to_string()).await?;
    if png.is_empty() {
        bail!("no icon for {bundle_id} (is it installed?)");
    }
    let out = out.unwrap_or_else(|| PathBuf::from(format!("{bundle_id}.png")));
    std::fs::write(&out, png)?;
    Ok(out)
}

pub async fn wallpaper(udid: &str, lock: bool, out: Option<PathBuf>) -> Result<PathBuf> {
    let p = provider(udid).await?;
    let mut sb = idevice::springboardservices::SpringBoardServicesClient::connect(&p).await?;
    let png = if lock {
        sb.get_lock_screen_wallpaper_preview_pngdata().await?
    } else {
        sb.get_home_screen_wallpaper_preview_pngdata().await?
    };
    let out = out.unwrap_or_else(|| PathBuf::from(if lock { "lockscreen.png" } else { "homescreen.png" }));
    std::fs::write(&out, png)?;
    Ok(out)
}

pub async fn layout_backup(udid: &str, out: &Path) -> Result<()> {
    let p = provider(udid).await?;
    let mut sb = idevice::springboardservices::SpringBoardServicesClient::connect(&p).await?;
    let state = sb.get_icon_state(None).await?;
    state.to_file_xml(out)?;
    Ok(())
}

pub async fn layout_restore(udid: &str, file: &Path) -> Result<()> {
    let v = plist::Value::from_file(file).with_context(|| format!("can't read {}", file.display()))?;
    let p = provider(udid).await?;
    let mut sb = idevice::springboardservices::SpringBoardServicesClient::connect(&p).await?;
    sb.set_icon_state(v).await?;
    Ok(())
}

// ------------------------------------------------------------ location

pub async fn location(udid: &str, coords: Option<(f64, f64)>) -> Result<()> {
    let p = provider(udid).await?;
    let mut s = idevice::simulate_location::LocationSimulationService::connect(&p).await.context(
        "location service unavailable: it needs Developer Mode on and the Developer Disk Image mounted",
    )?;
    match coords {
        Some((lat, lon)) => s.set(&lat.to_string(), &lon.to_string()).await?,
        None => s.clear().await?,
    }
    Ok(())
}

// ------------------------------------------------------------ AFC (Media folder)

async fn afc(udid: &str) -> Result<AfcClient> {
    let p = provider(udid).await?;
    Ok(AfcClient::connect(&p).await?)
}

async fn app_afc(udid: &str, bundle_id: &str, documents_only: bool) -> Result<AfcClient> {
    let p = provider(udid).await?;
    let ha = idevice::house_arrest::HouseArrestClient::connect(&p).await?;
    let c = if documents_only { ha.vend_documents(bundle_id).await } else { ha.vend_container(bundle_id).await };
    c.with_context(|| format!("can't open {bundle_id} (only sideloaded or file-sharing apps can be opened)"))
}

pub async fn ls(c: &mut AfcClient, path: &str) -> Result<Vec<Value>> {
    let mut out = vec![];
    let mut names = c.list_dir(path.to_string()).await?;
    names.sort();
    for n in names {
        if n == "." || n == ".." {
            continue;
        }
        let full = format!("{}/{}", path.trim_end_matches('/'), n);
        let (size, kind, modified) = match c.get_file_info(full.clone()).await {
            Ok(i) => (i.size, i.st_ifmt.clone(), i.modified.format("%Y-%m-%d %H:%M").to_string()),
            Err(_) => (0, "?".into(), String::new()),
        };
        out.push(json!({ "name": n, "path": full, "size": size, "type": kind, "modified": modified }));
    }
    Ok(out)
}

pub async fn ls_media(udid: &str, path: &str, app: Option<&str>) -> Result<Vec<Value>> {
    let mut c = match app {
        Some(b) => app_afc(udid, b, false).await?,
        None => afc(udid).await?,
    };
    ls(&mut c, path).await
}

async fn pull_rec(c: &mut AfcClient, remote: &str, local: &Path, count: &mut usize) -> Result<()> {
    let info = c.get_file_info(remote.to_string()).await.with_context(|| format!("{remote} not found"))?;
    if info.st_ifmt == "S_IFDIR" {
        std::fs::create_dir_all(local)?;
        for n in c.list_dir(remote.to_string()).await? {
            if n == "." || n == ".." {
                continue;
            }
            let r = format!("{}/{}", remote.trim_end_matches('/'), n);
            Box::pin(pull_rec(c, &r, &local.join(&n), count)).await?;
        }
    } else {
        if let Some(parent) = local.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let mut f = c.open(remote.to_string(), AfcFopenMode::RdOnly).await?;
        let data = f.read_entire().await?;
        f.close().await?;
        std::fs::write(local, data)?;
        *count += 1;
    }
    Ok(())
}

async fn push_rec(c: &mut AfcClient, local: &Path, remote: &str, count: &mut usize) -> Result<()> {
    if local.is_dir() {
        let _ = c.mk_dir(remote.to_string()).await;
        for e in std::fs::read_dir(local)? {
            let e = e?;
            let r = format!("{}/{}", remote.trim_end_matches('/'), e.file_name().to_string_lossy());
            Box::pin(push_rec(c, &e.path(), &r, count)).await?;
        }
    } else {
        let data = std::fs::read(local)?;
        let mut f = c.open(remote.to_string(), AfcFopenMode::Wr).await?;
        f.write_entire(&data).await?;
        f.close().await?;
        *count += 1;
    }
    Ok(())
}

pub async fn pull(udid: &str, app: Option<&str>, remote: &str, local: &Path) -> Result<usize> {
    let mut c = match app {
        Some(b) => app_afc(udid, b, false).await?,
        None => afc(udid).await?,
    };
    let mut n = 0;
    pull_rec(&mut c, remote, local, &mut n).await?;
    Ok(n)
}

pub async fn push(udid: &str, app: Option<&str>, local: &Path, remote: &str) -> Result<usize> {
    let mut c = match app {
        Some(b) => app_afc(udid, b, false).await?,
        None => afc(udid).await?,
    };
    let mut n = 0;
    push_rec(&mut c, local, remote, &mut n).await?;
    Ok(n)
}

pub async fn rm(udid: &str, app: Option<&str>, remote: &str) -> Result<()> {
    let mut c = match app {
        Some(b) => app_afc(udid, b, false).await?,
        None => afc(udid).await?,
    };
    c.remove_all(remote.to_string()).await?;
    Ok(())
}

pub async fn backup_docs(udid: &str, bundle_id: &str, dir: &Path) -> Result<usize> {
    let mut c = app_afc(udid, bundle_id, false).await?;
    let mut n = 0;
    pull_rec(&mut c, "/Documents", &dir.join("Documents"), &mut n).await?;
    if c.get_file_info("/Library".to_string()).await.is_ok() {
        let _ = pull_rec(&mut c, "/Library/Preferences", &dir.join("Library").join("Preferences"), &mut n).await;
    }
    Ok(n)
}

pub async fn restore_docs(udid: &str, bundle_id: &str, dir: &Path) -> Result<usize> {
    let mut c = app_afc(udid, bundle_id, false).await?;
    let mut n = 0;
    let docs = if dir.join("Documents").is_dir() { dir.join("Documents") } else { dir.to_path_buf() };
    push_rec(&mut c, &docs, "/Documents", &mut n).await?;
    let prefs = dir.join("Library").join("Preferences");
    if prefs.is_dir() {
        push_rec(&mut c, &prefs, "/Library/Preferences", &mut n).await?;
    }
    Ok(n)
}

/// Free bytes on the data partition, if the device reports it.
pub async fn free_space(udid: &str) -> Option<u64> {
    let mut c = afc(udid).await.ok()?;
    c.get_device_info().await.ok().map(|i| i.free_bytes as u64)
}
