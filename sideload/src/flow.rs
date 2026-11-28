//! The install pipeline: fetch -> unpack -> check -> patch -> sign -> install -> track.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use clap::Args;
use isideload::dev::devices::DevicesApi;
use isideload::dev::teams::DeveloperTeam;
use serde_json::{Value, json};

use crate::Ctx;
use crate::auth::{self, Sl, SlOpts};
use crate::device::{self, Device};
use crate::ipa::{self, Work};
use crate::patch::PatchOpts;
use crate::store::{AppsDb, TrackedApp};
use crate::util::{self, RcExt, progress, say};

#[derive(Args, Clone, Default, Debug)]
pub struct InstallOpts {
    #[command(flatten)]
    pub patch: PatchOpts,
    /// The IPA is already signed: just copy it to the device
    #[arg(long)]
    pub no_sign: bool,
    /// Install even if the pre-flight check finds problems
    #[arg(long)]
    pub force: bool,
    /// Download again even if the URL is cached
    #[arg(long)]
    pub redownload: bool,
    /// Retry the device transfer this many times if it fails (cable glitches, phone locked)
    #[arg(long, default_value_t = 2)]
    pub retries: u32,
    /// When both certificates are used up, revoke the oldest without asking
    #[arg(long)]
    pub revoke_oldest: bool,
    /// Don't remember the app for `ipasl refresh`
    #[arg(long)]
    pub no_track: bool,
    /// Don't put a pairing file into SideStore/LiveContainer after install
    #[arg(long)]
    pub no_pairing: bool,
}

/// One login reused for many apps of the same account.
#[derive(Default)]
pub struct Session {
    cur: Option<(String, Sl, DeveloperTeam)>,
}

impl Session {
    pub async fn get(&mut self, ctx: &Ctx, opts: SlOpts) -> Result<&mut (String, Sl, DeveloperTeam)> {
        let email = auth::resolve_email(ctx)?;
        if self.cur.as_ref().is_none_or(|(e, _, _)| *e != email) {
            let (sl, team) = auth::sideloader(ctx, opts).await?;
            self.cur = Some((email, sl, team));
        }
        Ok(self.cur.as_mut().unwrap())
    }
}

const SPECIAL_IDS: &[&str] = &["com.SideStore.SideStore", "com.rileytestut.AltStore", "app.stik.store", "com.kdt.livecontainer"];

pub fn is_url(s: &str) -> bool {
    s.starts_with("http://") || s.starts_with("https://")
}

/// Local path for `src` (downloads URLs into the cache).
pub async fn fetch(src: &str, redownload: bool) -> Result<PathBuf> {
    if is_url(src) {
        return ipa::download(src, redownload).await;
    }
    let p = PathBuf::from(src);
    if !p.exists() {
        bail!("{src} not found");
    }
    Ok(p)
}

fn dir_size(p: &Path) -> u64 {
    walkdir::WalkDir::new(p)
        .into_iter()
        .filter_map(|e| e.ok())
        .filter_map(|e| e.metadata().ok())
        .filter(|m| m.is_file())
        .map(|m| m.len())
        .sum()
}

/// ExpirationDate of embedded.mobileprovision inside a signed app.
pub fn profile_expiry(app: &Path) -> Option<i64> {
    let der = std::fs::read(app.join("embedded.mobileprovision")).ok()?;
    let start = device::find(&der, b"<?xml")?;
    let end = device::find(&der[start..], b"</plist>")? + start + 8;
    let v: plist::Value = plist::from_bytes(&der[start..end]).ok()?;
    v.as_dictionary()?.get("ExpirationDate")?.as_date().map(|d| util::plist_date(&d))
}

/// Unpack, check and patch. Returns (work dir, .app dir, patch log).
pub fn prepare(src: &Path, o: &InstallOpts, dev: Option<&Device>) -> Result<(Work, PathBuf, Vec<String>)> {
    let work = Work::new("app")?;
    say(format!("Unpacking {}", src.display()));
    let app = ipa::unpack(src, &work.dir)?;
    let (info, errors, warnings) = ipa::check(&app, dev.map(|d| d.version.as_str()), dev.map(|d| d.model.as_str()))?;
    for w in &warnings {
        say(format!("  note: {w}"));
    }
    if !errors.is_empty() {
        for e in &errors {
            say(format!("  problem: {e}"));
        }
        if !o.force {
            bail!("the app won't work on this device ({} problem(s) above). Use --force to try anyway", errors.len());
        }
    }
    util::event("app_info", info);
    let log = crate::patch::apply(&app, &o.patch, &work.dir)?;
    for l in &log {
        say(format!("  patch: {l}"));
    }
    Ok((work, app, log))
}

async fn transfer(dev: &Device, app: &Path, retries: u32) -> Result<()> {
    let mut attempt = 0;
    loop {
        let p = device::provider(&dev.udid).await?;
        let r = isideload::sideload::install::install_app(&p, app, |pct| progress("installing", pct as f64)).await.rc();
        match r {
            Ok(()) => return Ok(()),
            Err(e) if attempt < retries => {
                attempt += 1;
                say(format!("\n  transfer failed ({e:#}); retrying {attempt}/{retries} in 3 s. Keep the phone unlocked."));
                tokio::time::sleep(std::time::Duration::from_secs(3)).await;
            }
            Err(e) => return Err(explain_install_error(e)),
        }
    }
}

fn explain_install_error(e: anyhow::Error) -> anyhow::Error {
    let m = format!("{e:#}");
    let hint = if m.contains("ApplicationVerificationFailed") || m.contains("0xe8008015") {
        "the profile doesn't cover this device or the signature is bad; try `ipasl install` again (the device is registered on the first try)"
    } else if m.contains("DeviceOSVersionTooLow") || m.contains("MinimumOSVersion") {
        "the app needs a newer iOS; --min-os can lower the requirement, but the app may crash"
    } else if m.contains("0xe800801c") || m.contains("No space") || m.contains("InsufficientStorage") {
        "not enough free space on the device"
    } else if m.contains("MismatchedApplicationIdentifierEntitlement") {
        "an app with this bundle id is installed from another team; delete it first or use --clone"
    } else if m.contains("0xe8000067") || m.contains("Unable to Verify") {
        "trust the developer: Settings > General > VPN & Device Management > your Apple ID > Trust"
    } else if m.contains("DeveloperMode") || m.contains("0xe800801a") {
        "turn on Developer Mode: ipasl device devmode reveal, then Settings > Privacy & Security > Developer Mode"
    } else if m.contains("ExtensionsLimit") || m.contains("maximum number of apps") {
        "free accounts may have only 3 sideloaded apps at once; delete one or use --remove-extensions"
    } else {
        ""
    };
    if hint.is_empty() { e } else { anyhow::anyhow!("{m}\nhint: {hint}") }
}

/// Copy the original IPA into the cache so `refresh` can sign it again.
fn cache_source(src: &Path, bundle: &str) -> Option<String> {
    let dir = AppsDb::cache_dir().ok()?;
    let dst = dir.join(format!("{bundle}.ipa"));
    if src == dst {
        return Some(dst.to_string_lossy().into_owned());
    }
    if src.is_dir() {
        let w = Work::new("cache").ok()?;
        ipa::unpack(src, &w.dir).ok()?;
        ipa::pack(&w.dir.join("Payload"), &dst).ok()?;
    } else {
        std::fs::copy(src, &dst).ok()?;
    }
    Some(dst.to_string_lossy().into_owned())
}

/// Sign and install one app on `dev`.
pub async fn install_one(ctx: &Ctx, sess: &mut Session, dev: &Device, src: &str, o: &InstallOpts) -> Result<Value> {
    let local = fetch(src, o.redownload).await?;
    let (_work, app, _log) = prepare(&local, o, Some(dev))?;
    let info = ipa::read_plist(&app)?;
    let name = {
        let n = ipa::s(&info, "CFBundleDisplayName");
        if n.is_empty() { ipa::s(&info, "CFBundleName").to_string() } else { n.to_string() }
    };
    let orig_id = ipa::s(&info, "CFBundleIdentifier").to_string();
    let version = ipa::s(&info, "CFBundleShortVersionString").to_string();

    let need = dir_size(&app);
    if let Some(free) = crate::tools::free_space(&dev.udid).await
        && free < need + need / 5 + 50 * 1024 * 1024
    {
        let msg = format!(
            "the device has {} MB free, the app needs about {} MB",
            free / 1_048_576,
            (need + need / 5) / 1_048_576
        );
        if !o.force {
            bail!("{msg}. Free some space or pass --force");
        }
        say(format!("  warning: {msg}"));
    }

    if o.no_sign {
        say(format!("Installing {name} as is (no re-signing)"));
        transfer(dev, &app, o.retries).await?;
        return Ok(json!({ "name": name, "bundle_id": orig_id, "version": version, "signed": false }));
    }

    let opts = SlOpts { revoke_oldest: o.revoke_oldest, register_all_extensions: o.patch.register_all_extensions };
    let (email, sl, team) = sess.get(ctx, opts).await?;
    let email = email.clone();
    let team = team.clone();

    // free accounts: at most 3 apps signed by the team can be active at once
    if let Ok(apps) = device::apps(&dev.udid, false).await {
        let mine: Vec<_> = apps
            .iter()
            .filter(|a| a.sideloaded && a.team.as_deref() == Some(team.team_id.as_str()) && !a.bundle_id.starts_with(&orig_id))
            .collect();
        if mine.len() >= 3 {
            say(format!(
                "  warning: {} apps from this team are already on the device ({}). Free accounts allow 3; the install may fail. Remove one with: ipasl device uninstall <id>",
                mine.len(),
                mine.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", ")
            ));
        }
    }

    say(format!("Registering {} ({}) with the team", dev.name, dev.udid));
    sl.get_dev_session()
        .ensure_device_registered(&team, &dev.name, &dev.udid, None)
        .await
        .rc()
        .context("couldn't register the device with your Apple ID")?;

    let pairing = if SPECIAL_IDS.contains(&orig_id.as_str()) && !o.no_pairing {
        say("This app wants a pairing file; preparing one");
        match device::pairing_file(ctx, dev).await {
            Ok(p) => Some(p),
            Err(e) => {
                say(format!("  couldn't make a pairing file ({e:#}); the app will ask for one later"));
                None
            }
        }
    } else {
        None
    };

    say(format!("Signing {name} {version}"));
    let (signed, special) = sl
        .sign_app(
            app.clone(),
            Some(team.clone()),
            o.patch.increased_memory,
            Some(|p: f32| async move { progress("signing", (p as f64 * 100.0).min(100.0)) }),
            pairing.as_deref(),
            Some(&dev.udid),
        )
        .await
        .rc()?;
    progress("signing", 100.0);
    let signed_info = ipa::read_plist(&signed)?;
    let final_id = ipa::s(&signed_info, "CFBundleIdentifier").to_string();
    let expires = profile_expiry(&signed).unwrap_or(util::now() + 7 * 86400);

    say(format!("Sending to {}", dev.name));
    let res = transfer(dev, &signed, o.retries).await;
    let _ = std::fs::remove_dir_all(&signed);
    res?;

    if let (Some(sp), Some(pf)) = (&special, &pairing) {
        // isideload already embedded it for SideStore; LiveContainer wants it in Documents too
        let path = match sp {
            isideload::sideload::application::SpecialApp::LiveContainer
            | isideload::sideload::application::SpecialApp::SideStoreLc => Some("SideStore/Documents/ALTPairingFile.mobiledevicepairing"),
            _ => None,
        };
        if let Some(path) = path
            && let Err(e) = device::place_file(&dev.udid, &final_id, path, pf).await
        {
            say(format!("  couldn't place the pairing file: {e:#}"));
        }
    }

    if !o.no_track {
        let mut db = AppsDb::load()?;
        let source = if is_url(src) { cache_source(&local, &orig_id).or(Some(src.to_string())) } else { cache_source(&local, &orig_id) };
        db.upsert(TrackedApp {
            bundle_id: final_id.clone(),
            original_bundle_id: orig_id.clone(),
            name: name.clone(),
            version: version.clone(),
            account: email.clone(),
            team_id: team.team_id.clone(),
            udid: dev.udid.clone(),
            device_name: dev.name.clone(),
            installed_at: util::now(),
            expires_at: expires,
            source,
            patch: o.patch.clone(),
        });
        db.save()?;
    }
    say(format!("Done: {name} is on {}. Expires {} ({}).", dev.name, util::fmt_ts(expires), util::rel(expires)));
    Ok(json!({
        "name": name, "bundle_id": final_id, "original_bundle_id": orig_id, "version": version,
        "account": email, "team": team.team_id, "device": dev.udid, "expires": expires,
        "special": special.map(|s| s.to_string()),
    }))
}

/// Sign without installing; writes a new .ipa.
pub async fn sign_to(ctx: &Ctx, src: &str, out: &Path, o: &InstallOpts, udid: Option<&Device>) -> Result<Value> {
    let local = fetch(src, o.redownload).await?;
    let (_work, app, _) = prepare(&local, o, udid)?;
    let opts = SlOpts { revoke_oldest: o.revoke_oldest, register_all_extensions: o.patch.register_all_extensions };
    let mut sess = Session::default();
    let (_, sl, team) = sess.get(ctx, opts).await?;
    let team = team.clone();
    if let Some(d) = udid {
        sl.get_dev_session().ensure_device_registered(&team, &d.name, &d.udid, None).await.rc()?;
    }
    let (signed, _) = sl
        .sign_app(
            app,
            Some(team.clone()),
            o.patch.increased_memory,
            Some(|p: f32| async move { progress("signing", (p as f64 * 100.0).min(100.0)) }),
            None,
            udid.map(|d| d.udid.as_str()),
        )
        .await
        .rc()?;
    progress("signing", 100.0);
    let pw = Work::new("out")?;
    let dst = pw.dir.join("Payload").join(signed.file_name().context("bad signed path")?);
    ipa::copy_dir(&signed, &dst)?;
    let _ = std::fs::remove_dir_all(&signed);
    ipa::pack(&pw.dir.join("Payload"), out)?;
    let exp = profile_expiry(&dst);
    Ok(json!({ "output": out, "team": team.team_id, "expires": exp }))
}

/// Patch only (no signing) and write a new .ipa.
pub fn patch_to(src: &Path, out: &Path, o: &InstallOpts) -> Result<Vec<String>> {
    let (work, _app, log) = prepare(src, o, None)?;
    ipa::pack(&work.dir.join("Payload"), out)?;
    Ok(log)
}

/// Re-sign tracked apps that expire soon, on connected devices.
pub async fn refresh(ctx: &Ctx, within_days: f64, all: bool, only: &[String], revoke_oldest: bool) -> Result<Value> {
    let devs = device::list().await?;
    let db = AppsDb::load()?;
    let limit = util::now() + (within_days * 86400.0) as i64;
    let mut todo: Vec<TrackedApp> = db
        .apps
        .iter()
        .filter(|a| devs.iter().any(|d| d.udid == a.udid))
        .filter(|a| all || a.expires_at <= limit)
        .filter(|a| only.is_empty() || only.iter().any(|o| a.bundle_id.contains(o) || a.name.eq_ignore_ascii_case(o)))
        .cloned()
        .collect();
    todo.sort_by(|a, b| a.account.cmp(&b.account).then(a.expires_at.cmp(&b.expires_at)));
    let skipped_offline = db.apps.iter().filter(|a| !devs.iter().any(|d| d.udid == a.udid)).count();
    if todo.is_empty() {
        say(format!(
            "Nothing to refresh (no tracked app on a connected device expires within {within_days} days){}",
            if skipped_offline > 0 { format!("; {skipped_offline} app(s) are on devices that aren't connected") } else { String::new() }
        ));
        return Ok(json!({ "refreshed": [], "failed": [] }));
    }
    let mut sess = Session::default();
    let mut ok = vec![];
    let mut failed = vec![];
    for a in todo {
        let Some(src) = a.source.clone() else {
            failed.push(json!({ "bundle_id": a.bundle_id, "error": "no saved copy of the IPA; install it again with ipasl install" }));
            continue;
        };
        let dev = devs.iter().find(|d| d.udid == a.udid).unwrap().clone();
        let mut c = ctx.clone();
        c.g.account = Some(a.account.clone());
        c.g.team = Some(a.team_id.clone());
        let o = InstallOpts { patch: a.patch.clone(), revoke_oldest, retries: 2, force: true, ..Default::default() };
        say(format!("\n== {} on {} (expires {})", a.name, a.device_name, util::rel(a.expires_at)));
        match install_one(&c, &mut sess, &dev, &src, &o).await {
            Ok(v) => ok.push(v),
            Err(e) => {
                say(format!("  failed: {e:#}"));
                failed.push(json!({ "bundle_id": a.bundle_id, "error": format!("{e:#}") }));
            }
        }
    }
    Ok(json!({ "refreshed": ok, "failed": failed }))
}
