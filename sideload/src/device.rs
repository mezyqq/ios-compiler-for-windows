//! Talking to the iPhone/iPad over usbmuxd: listing, info, apps, pairing files,
//! provisioning profiles installed on the device.

use std::collections::BTreeMap;

use anyhow::{Context, Result, anyhow, bail};
use base64::prelude::*;
use idevice::{
    IdeviceService,
    house_arrest::HouseArrestClient,
    installation_proxy::InstallationProxyClient,
    lockdown::LockdownClient,
    misagent::MisagentClient,
    provider::{IdeviceProvider, UsbmuxdProvider},
    remote_pairing::{RemotePairingLockdownService, RpPairingFile},
    usbmuxd::{Connection, UsbmuxdAddr, UsbmuxdConnection},
};
use plist_macro::{plist, plist_to_xml_bytes};
use serde::Serialize;
use serde_json::{Value, json};

use crate::Ctx;
use crate::util::say;

#[derive(Serialize, Clone, Debug)]
pub struct Device {
    pub name: String,
    pub udid: String,
    pub connection: String,
    pub version: String,
    pub model: String,
}

fn no_usbmuxd_hint() -> &'static str {
    if cfg!(windows) {
        "Can't reach Apple's device service. Install iTunes (the apple.com or Microsoft Store build) or the \"Apple Devices\" app, then plug the phone in and tap Trust."
    } else if cfg!(target_os = "macos") {
        "Can't reach usbmuxd."
    } else {
        "Can't reach usbmuxd. Install and start it: sudo apt install usbmuxd (Debian/Ubuntu), sudo dnf install usbmuxd (Fedora), pkg install usbmuxd (FreeBSD)."
    }
}

pub async fn usbmuxd() -> Result<UsbmuxdConnection> {
    UsbmuxdConnection::default().await.map_err(|e| anyhow!("{}\n({e})", no_usbmuxd_hint()))
}

fn addr() -> Result<UsbmuxdAddr> {
    UsbmuxdAddr::from_env_var().map_err(|e| anyhow!("bad USBMUXD_SOCKET_ADDRESS: {e}"))
}

pub async fn list() -> Result<Vec<Device>> {
    let mut mux = usbmuxd().await?;
    let devs = mux.get_devices().await?;
    let addr = addr()?;
    let mut out = Vec::new();
    let mut seen = std::collections::HashSet::new();
    // a phone on USB *and* Wi-Fi shows up twice; keep USB
    let mut devs = devs;
    devs.sort_by_key(|d| !matches!(d.connection_type, Connection::Usb));
    for d in devs {
        if !seen.insert(d.udid.clone()) {
            continue;
        }
        let provider = d.to_provider(addr.clone(), "ipasl");
        let connection = match d.connection_type {
            Connection::Usb => "USB",
            Connection::Network(_) => "Wi-Fi",
            Connection::Unknown(_) => "?",
        }
        .to_string();
        let (name, version, model) = match LockdownClient::connect(&provider).await {
            Ok(mut lc) => {
                let g = async |lc: &mut LockdownClient, k: &str| {
                    lc.get_value(Some(k), None)
                        .await
                        .ok()
                        .and_then(|v| v.as_string().map(|s| s.to_string()))
                        .unwrap_or_default()
                };
                (g(&mut lc, "DeviceName").await, g(&mut lc, "ProductVersion").await, g(&mut lc, "ProductType").await)
            }
            Err(e) => (format!("(locked or not trusted: {e})"), String::new(), String::new()),
        };
        out.push(Device { name, udid: d.udid.clone(), connection, version, model });
    }
    Ok(out)
}

/// The device named by --udid (or a unique prefix / name), or the only one plugged in.
pub async fn pick(ctx: &Ctx) -> Result<Device> {
    let devs = list().await?;
    if devs.is_empty() {
        bail!("no iPhone/iPad found. Plug it in with a cable, unlock it and tap \"Trust\".");
    }
    if let Some(want) = &ctx.g.udid {
        let w = want.to_lowercase();
        let m: Vec<&Device> = devs
            .iter()
            .filter(|d| d.udid.to_lowercase().starts_with(&w) || d.name.to_lowercase() == w)
            .collect();
        return match m.len() {
            1 => Ok(m[0].clone()),
            0 => bail!("no connected device matches '{want}'"),
            _ => bail!("'{want}' matches several devices, give more of the UDID"),
        };
    }
    if devs.len() > 1 {
        let names: Vec<String> = devs.iter().map(|d| format!("  {}  {}", d.udid, d.name)).collect();
        bail!("several devices are connected, pick one with --udid:\n{}", names.join("\n"));
    }
    Ok(devs.into_iter().next().unwrap())
}

pub async fn provider(udid: &str) -> Result<UsbmuxdProvider> {
    let mut mux = usbmuxd().await?;
    let d = mux.get_device(udid).await.with_context(|| format!("device {udid} disconnected"))?;
    Ok(d.to_provider(addr()?, "ipasl"))
}

pub fn version_below(v: &str, maj: u32, min: u32) -> bool {
    let mut p = v.split('.').map(|s| s.chars().take_while(|c| c.is_ascii_digit()).collect::<String>().parse::<u32>().unwrap_or(0));
    (p.next().unwrap_or(0), p.next().unwrap_or(0)) < (maj, min)
}

fn pv_json(v: &plist::Value) -> Value {
    match v {
        plist::Value::String(s) => json!(s),
        plist::Value::Boolean(b) => json!(b),
        plist::Value::Integer(i) => i.as_signed().map(|x| json!(x)).or(i.as_unsigned().map(|x| json!(x))).unwrap_or(Value::Null),
        plist::Value::Real(r) => json!(r),
        plist::Value::Data(d) => json!(format!("<{} bytes>", d.len())),
        plist::Value::Date(d) => json!(crate::util::plist_date(d)),
        plist::Value::Array(a) => Value::Array(a.iter().map(pv_json).collect()),
        plist::Value::Dictionary(m) => Value::Object(m.iter().map(|(k, v)| (k.clone(), pv_json(v))).collect()),
        _ => Value::Null,
    }
}

/// Everything interesting lockdown will tell us (some keys need a paired session).
pub async fn info(udid: &str) -> Result<Value> {
    let p = provider(udid).await?;
    let mut lc = LockdownClient::connect(&p).await?;
    if let Ok(pf) = p.get_pairing_file().await {
        let _ = lc.start_session(&pf).await;
    }
    let all = lc.get_value(None, None).await?;
    let mut out = serde_json::Map::new();
    if let Some(d) = all.as_dictionary() {
        for k in [
            "DeviceName", "ProductType", "ProductVersion", "BuildVersion", "HardwareModel", "ModelNumber",
            "CPUArchitecture", "DeviceClass", "UniqueDeviceID", "SerialNumber", "WiFiAddress", "BluetoothAddress",
            "TimeZone", "ActivationState", "PasswordProtected", "RegionInfo",
        ] {
            if let Some(v) = d.get(k) {
                out.insert(k.into(), pv_json(v));
            }
        }
    }
    if let Ok(v) = lc.get_value(Some("DeveloperModeStatus"), Some("com.apple.security.mac.amfi")).await {
        out.insert("DeveloperMode".into(), pv_json(&v));
    }
    if let Ok(v) = lc.get_value(None, Some("com.apple.disk_usage")).await
        && let Some(d) = v.as_dictionary()
    {
        for k in ["TotalDataCapacity", "TotalDataAvailable", "AmountDataAvailable", "TotalDiskCapacity"] {
            if let Some(v) = d.get(k) {
                out.insert(k.into(), pv_json(v));
            }
        }
    }
    if let Ok(v) = lc.get_value(None, Some("com.apple.mobile.battery")).await
        && let Some(d) = v.as_dictionary()
    {
        if let Some(v) = d.get("BatteryCurrentCapacity") {
            out.insert("Battery".into(), pv_json(v));
        }
        if let Some(v) = d.get("BatteryIsCharging") {
            out.insert("Charging".into(), pv_json(v));
        }
    }
    Ok(Value::Object(out))
}

#[derive(Serialize, Clone)]
pub struct InstalledApp {
    pub bundle_id: String,
    pub name: String,
    pub version: String,
    pub sideloaded: bool,
    pub team: Option<String>,
}

pub async fn apps(udid: &str, include_system: bool) -> Result<Vec<InstalledApp>> {
    let p = provider(udid).await?;
    let mut ip = InstallationProxyClient::connect(&p).await?;
    let list = ip.get_apps(Some(if include_system { "Any" } else { "User" }), None).await?;
    let mut out: Vec<InstalledApp> = list
        .into_iter()
        .map(|(id, v)| {
            let d = v.as_dictionary();
            let s = |k: &str| d.and_then(|d| d.get(k)).and_then(|x| x.as_string()).unwrap_or("").to_string();
            let name = {
                let n = s("CFBundleDisplayName");
                if n.is_empty() { s("CFBundleName") } else { n }
            };
            let signer = s("SignerIdentity");
            let profile = d.and_then(|d| d.get("ProfileValidated")).and_then(|x| x.as_boolean()).unwrap_or(false);
            let team = d
                .and_then(|d| d.get("Entitlements"))
                .and_then(|e| e.as_dictionary())
                .and_then(|e| e.get("com.apple.developer.team-identifier"))
                .and_then(|x| x.as_string())
                .map(|s| s.to_string());
            InstalledApp {
                bundle_id: id,
                name,
                version: s("CFBundleShortVersionString"),
                sideloaded: profile || signer.starts_with("Apple Development") || signer.starts_with("iPhone Developer"),
                team,
            }
        })
        .collect();
    out.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    Ok(out)
}

pub async fn uninstall(udid: &str, bundle_id: &str) -> Result<()> {
    let p = provider(udid).await?;
    let mut ip = InstallationProxyClient::connect(&p).await?;
    ip.uninstall(bundle_id, None).await?;
    Ok(())
}

// ------------------------------------------------------------ profiles on the device

#[derive(Serialize)]
pub struct DeviceProfile {
    pub uuid: String,
    pub name: String,
    pub app_id: String,
    pub team: String,
    pub expires: i64,
}

fn parse_profile(der: &[u8]) -> Option<DeviceProfile> {
    // the plist sits in clear text inside the CMS envelope
    let start = find(der, b"<?xml")?;
    let end = find(&der[start..], b"</plist>")? + start + 8;
    let v: plist::Value = plist::from_bytes(&der[start..end]).ok()?;
    let d = v.as_dictionary()?;
    let s = |k: &str| d.get(k).and_then(|x| x.as_string()).unwrap_or("").to_string();
    let ent = d.get("Entitlements").and_then(|e| e.as_dictionary());
    Some(DeviceProfile {
        uuid: s("UUID"),
        name: s("Name"),
        app_id: ent
            .and_then(|e| e.get("application-identifier"))
            .and_then(|x| x.as_string())
            .unwrap_or("")
            .to_string(),
        team: d
            .get("TeamIdentifier")
            .and_then(|x| x.as_array())
            .and_then(|a| a.first())
            .and_then(|x| x.as_string())
            .unwrap_or("")
            .to_string(),
        expires: d.get("ExpirationDate").and_then(|x| x.as_date()).map(|d| crate::util::plist_date(&d)).unwrap_or(0),
    })
}

pub fn find(h: &[u8], n: &[u8]) -> Option<usize> {
    h.windows(n.len()).position(|w| w == n)
}

pub async fn profiles(udid: &str) -> Result<Vec<DeviceProfile>> {
    let p = provider(udid).await?;
    let mut mis = MisagentClient::connect(&p).await?;
    let all = mis.copy_all().await?;
    let mut v: Vec<DeviceProfile> = all.iter().filter_map(|b| parse_profile(b)).collect();
    v.sort_by_key(|p| p.expires);
    Ok(v)
}

pub async fn remove_profile(udid: &str, uuid: &str) -> Result<()> {
    let p = provider(udid).await?;
    let mut mis = MisagentClient::connect(&p).await?;
    mis.remove(uuid).await?;
    Ok(())
}

// ------------------------------------------------------------ pairing files

/// Apps that want a pairing file, and where it goes inside their Documents.
pub const PAIRING_APPS: &[(&str, &str)] = &[
    ("SideStore", "ALTPairingFile.mobiledevicepairing;PairingFile_RemoteRP.plist;PairingFile_Lockdown.plist"),
    ("LiveContainer", "SideStore/Documents/ALTPairingFile.mobiledevicepairing"),
    ("Feather", "pairingFile.plist"),
    ("StikDebug", "pairingFile.plist"),
    ("StikDebug (Sideloaded)", "pairingFile.plist"),
    ("StikTest", "stiktest_pairing.plist"),
    ("Protokolle", "pairingFile.plist"),
    ("Antrag", "pairingFile.plist"),
    ("SparseBox", "pairingFile.plist"),
    ("StikStore", "pairingFile.plist"),
    ("ByeTunes", "pairing file/pairingFile.plist"),
    ("Reynard", "pairingFile.plist"),
    ("PanicAnalyzer", "pairingFile.plist"),
];

fn host_label(ctx: &Ctx, udid: &str) -> Result<String> {
    let key = format!("host_label_{udid}");
    if let Some(v) = ctx.secrets.get(&key)? {
        return Ok(v);
    }
    let id = uuid::Uuid::new_v4().simple().to_string();
    let h = format!("ipasl-{}", &id[..6]);
    ctx.secrets.set(&key, &h)?;
    Ok(h)
}

async fn lockdown_plist(dev: &Device, p: &UsbmuxdProvider) -> Result<plist::Value> {
    let mut mux = usbmuxd().await?;
    let mut pf = mux
        .get_pair_record(&dev.udid)
        .await
        .context("no pair record; unlock the device and tap Trust first")?;
    pf.udid = Some(dev.udid.clone());
    let mut lc = LockdownClient::connect(p).await?;
    lc.start_session(&pf).await?;
    // lets apps like SideStore talk to the phone over Wi-Fi later
    lc.set_value("EnableWifiDebugging", true.into(), Some("com.apple.mobile.wireless_lockdown"))
        .await
        .context("couldn't enable Wi-Fi debugging (is a passcode set and the phone unlocked?)")?;
    Ok(plist::Value::from_reader_xml(std::io::Cursor::new(pf.serialize()?))?)
}

async fn rppairing(ctx: &Ctx, dev: &Device, p: &UsbmuxdProvider) -> Result<plist::Value> {
    let key = format!("rppairing1.1_file_{}", dev.udid);
    if let Some(b64) = ctx.secrets.get(&key)?
        && let Ok(bytes) = BASE64_STANDARD.decode(b64)
        && let Ok(v) = plist::Value::from_reader_xml(std::io::Cursor::new(&bytes))
    {
        return Ok(v);
    }
    say("Creating a RemotePairing record (iOS 17.4+). Watch the phone: it may ask to Trust again.");
    let host = host_label(ctx, &dev.udid)?;
    let svc = RemotePairingLockdownService::connect(p).await?;
    let mut client = svc.into_client(&host)?;
    let mut rp = RpPairingFile::generate(&host);
    client.connect(&mut rp, async || "000000".to_string()).await?;
    let bytes = rp.to_bytes();
    ctx.secrets.set(&key, &BASE64_STANDARD.encode(&bytes))?;
    Ok(plist::Value::from_reader_xml(std::io::Cursor::new(&bytes))?)
}

/// The pairing file SideStore & co. expect, as XML plist bytes.
pub async fn pairing_file(ctx: &Ctx, dev: &Device) -> Result<Vec<u8>> {
    pairing_file_kind(ctx, dev, "auto").await
}

/// kind: "auto" (lockdown below iOS 17.4, lockdown+RemotePairing above), "lockdown", "rp".
pub async fn pairing_file_kind(ctx: &Ctx, dev: &Device, kind: &str) -> Result<Vec<u8>> {
    let p = provider(&dev.udid).await?;
    if kind == "rp" {
        let rp = rppairing(ctx, dev, &p).await?;
        let d = rp.as_dictionary().cloned().context("RemotePairing record is not a dictionary")?;
        return Ok(plist_to_xml_bytes(&d));
    }
    let lockdown = lockdown_plist(dev, &p).await?;
    if kind == "lockdown" || version_below(&dev.version, 17, 4) {
        let d = lockdown.as_dictionary().cloned().context("pair record is not a dictionary")?;
        return Ok(plist_to_xml_bytes(&d));
    }
    let rp = rppairing(ctx, dev, &p).await?;
    let merged = plist!(dict {
        :< lockdown,
        :< rp,
    });
    Ok(plist_to_xml_bytes(&merged))
}

pub fn reset_pairing(ctx: &Ctx, udid: &str) -> Result<()> {
    ctx.secrets.remove(&format!("rppairing1.1_file_{udid}"))?;
    ctx.secrets.remove(&format!("host_label_{udid}"))?;
    Ok(())
}

/// Write `data` to one or more `;`-separated paths in the app's Documents folder.
pub async fn place_file(udid: &str, bundle_id: &str, paths: &str, data: &[u8]) -> Result<()> {
    let p = provider(udid).await?;
    let ha = HouseArrestClient::connect(&p).await?;
    let mut afc = ha
        .vend_documents(bundle_id)
        .await
        .with_context(|| format!("can't open {bundle_id}'s Documents (only works for sideloaded / file-sharing apps)"))?;
    for path in paths.split(';').map(str::trim).filter(|s| !s.is_empty()) {
        if let Some((dir, _)) = path.rsplit_once('/') {
            let _ = afc.mk_dir(format!("/Documents/{dir}")).await;
        }
        let mut f = afc.open(format!("/Documents/{path}"), idevice::afc::opcode::AfcFopenMode::Wr).await?;
        f.write_entire(data).await?;
        f.close().await?;
    }
    Ok(())
}

#[derive(Serialize)]
pub struct PairingApp {
    pub name: String,
    pub bundle_id: String,
    pub path: String,
}

pub async fn pairing_apps(udid: &str) -> Result<Vec<PairingApp>> {
    let p = provider(udid).await?;
    let mut ip = InstallationProxyClient::connect(&p).await?;
    let list = ip.get_apps(Some("User"), None).await?;
    let mut found: BTreeMap<String, String> = BTreeMap::new();
    for (id, v) in list {
        let Some(n) = v.as_dictionary().and_then(|d| d.get("CFBundleDisplayName")).and_then(|x| x.as_string()) else {
            continue;
        };
        if PAIRING_APPS.iter().any(|(name, _)| *name == n) {
            if id.contains("com.stik.stikdebug") {
                found.insert(format!("{n} (Sideloaded)"), id);
            } else {
                found.insert(n.to_string(), id);
            }
        }
    }
    Ok(PAIRING_APPS
        .iter()
        .filter_map(|(n, path)| {
            found.get(*n).map(|id| PairingApp { name: n.to_string(), bundle_id: id.clone(), path: path.to_string() })
        })
        .collect())
}

/// Turn Wi-Fi sync (wireless lockdown) on or off, or just read it.
pub async fn wifi(udid: &str, set: Option<bool>) -> Result<bool> {
    let p = provider(udid).await?;
    let mut mux = usbmuxd().await?;
    let mut pf = mux.get_pair_record(udid).await.context("no pair record; unlock the device and tap Trust first")?;
    pf.udid = Some(udid.to_string());
    let mut lc = LockdownClient::connect(&p).await?;
    lc.start_session(&pf).await?;
    let dom = Some("com.apple.mobile.wireless_lockdown");
    if let Some(on) = set {
        lc.set_value("EnableWifiConnections", on.into(), dom).await?;
    }
    let v = lc.get_value(Some("EnableWifiConnections"), dom).await.ok();
    Ok(v.and_then(|v| v.as_boolean()).unwrap_or(false))
}
