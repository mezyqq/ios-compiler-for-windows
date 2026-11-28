//! Where ipasl keeps its stuff.
//!
//! * `config.json`  – accounts list, default account, anisette server (not secret)
//! * `secrets.json` – passwords, anisette state, signing keys, pairing records.
//!   On Windows every value is encrypted with DPAPI (tied to your Windows user).
//!   On Linux/FreeBSD/macOS the file is created with mode 0600.
//! * `apps.json`    – what was installed, when it expires, how to refresh it
//! * `apps/`        – copies of the original .ipa files for `ipasl refresh`

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use anyhow::{Context, Result};
use base64::prelude::*;
use isideload::util::storage::SideloadingStorage;
use rootcause::prelude::*;
use serde::{Deserialize, Serialize};

pub fn home() -> PathBuf {
    if let Ok(p) = std::env::var("IPASL_HOME")
        && !p.is_empty()
    {
        return PathBuf::from(p);
    }
    #[cfg(windows)]
    {
        if let Ok(p) = std::env::var("APPDATA") {
            return PathBuf::from(p).join("ipasl");
        }
    }
    #[cfg(not(windows))]
    {
        if let Ok(p) = std::env::var("XDG_CONFIG_HOME")
            && !p.is_empty()
        {
            return PathBuf::from(p).join("ipasl");
        }
        if let Ok(p) = std::env::var("HOME") {
            return PathBuf::from(p).join(".config").join("ipasl");
        }
    }
    PathBuf::from(".ipasl")
}

pub fn ensure_home() -> Result<PathBuf> {
    let h = home();
    std::fs::create_dir_all(&h).with_context(|| format!("can't create {}", h.display()))?;
    Ok(h)
}

fn write_private(path: &Path, data: &[u8]) -> Result<()> {
    let tmp = path.with_extension("tmp");
    #[cfg(unix)]
    {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&tmp)?;
        f.write_all(data)?;
    }
    #[cfg(not(unix))]
    std::fs::write(&tmp, data)?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

// ---------------------------------------------------------------- DPAPI

#[cfg(windows)]
mod dpapi {
    use anyhow::{Result, bail};
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData, CryptUnprotectData,
    };

    const ENTROPY: &[u8] = b"ipasl-secrets-v1";

    fn run(data: &[u8], protect: bool) -> Result<Vec<u8>> {
        unsafe {
            let input = CRYPT_INTEGER_BLOB { cbData: data.len() as u32, pbData: data.as_ptr() as *mut u8 };
            let entropy = CRYPT_INTEGER_BLOB { cbData: ENTROPY.len() as u32, pbData: ENTROPY.as_ptr() as *mut u8 };
            let mut out = CRYPT_INTEGER_BLOB { cbData: 0, pbData: std::ptr::null_mut() };
            let ok = if protect {
                CryptProtectData(&input, std::ptr::null(), &entropy, std::ptr::null(), std::ptr::null(), CRYPTPROTECT_UI_FORBIDDEN, &mut out)
            } else {
                CryptUnprotectData(&input, std::ptr::null_mut(), &entropy, std::ptr::null(), std::ptr::null(), CRYPTPROTECT_UI_FORBIDDEN, &mut out)
            };
            if ok == 0 {
                bail!("DPAPI call failed ({})", std::io::Error::last_os_error());
            }
            let v = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
            LocalFree(out.pbData as _);
            Ok(v)
        }
    }
    pub fn protect(d: &[u8]) -> Result<Vec<u8>> { run(d, true) }
    pub fn unprotect(d: &[u8]) -> Result<Vec<u8>> { run(d, false) }
}

fn seal(v: &str) -> Result<String> {
    #[cfg(windows)]
    {
        Ok(format!("dpapi:{}", BASE64_STANDARD.encode(dpapi::protect(v.as_bytes())?)))
    }
    #[cfg(not(windows))]
    {
        Ok(format!("b64:{}", BASE64_STANDARD.encode(v.as_bytes())))
    }
}

fn unseal(v: &str) -> Result<String> {
    if let Some(rest) = v.strip_prefix("dpapi:") {
        #[cfg(windows)]
        {
            let raw = BASE64_STANDARD.decode(rest)?;
            return Ok(String::from_utf8(dpapi::unprotect(&raw)?)?);
        }
        #[cfg(not(windows))]
        {
            let _ = rest;
            anyhow::bail!("this secret was encrypted on Windows and can't be read here");
        }
    }
    if let Some(rest) = v.strip_prefix("b64:") {
        return Ok(String::from_utf8(BASE64_STANDARD.decode(rest)?)?);
    }
    Ok(v.to_string())
}

// ---------------------------------------------------------------- secrets

/// File-backed `SideloadingStorage`, shared by isideload (anisette state,
/// private keys) and ipasl itself (passwords, pairing records).
pub struct Secrets {
    path: PathBuf,
    map: Mutex<BTreeMap<String, String>>,
}

impl Secrets {
    pub fn open() -> Result<Self> {
        let path = ensure_home()?.join("secrets.json");
        let map = if path.exists() {
            let txt = std::fs::read_to_string(&path)?;
            serde_json::from_str(&txt).with_context(|| format!("{} is damaged", path.display()))?
        } else {
            BTreeMap::new()
        };
        Ok(Self { path, map: Mutex::new(map) })
    }

    fn flush(&self, map: &BTreeMap<String, String>) -> Result<()> {
        write_private(&self.path, serde_json::to_string_pretty(map)?.as_bytes())
    }

    pub fn get(&self, key: &str) -> Result<Option<String>> {
        let map = self.map.lock().unwrap_or_else(|p| p.into_inner());
        match map.get(key) {
            Some(v) if !v.is_empty() => Ok(Some(unseal(v)?)),
            _ => Ok(None),
        }
    }

    pub fn set(&self, key: &str, value: &str) -> Result<()> {
        let mut map = self.map.lock().unwrap_or_else(|p| p.into_inner());
        map.insert(key.to_string(), seal(value)?);
        self.flush(&map)
    }

    pub fn remove(&self, key: &str) -> Result<bool> {
        let mut map = self.map.lock().unwrap_or_else(|p| p.into_inner());
        let had = map.remove(key).is_some();
        if had {
            self.flush(&map)?;
        }
        Ok(had)
    }

    pub fn remove_prefix(&self, prefix: &str) -> Result<usize> {
        let mut map = self.map.lock().unwrap_or_else(|p| p.into_inner());
        let keys: Vec<String> = map.keys().filter(|k| k.starts_with(prefix)).cloned().collect();
        for k in &keys {
            map.remove(k);
        }
        if !keys.is_empty() {
            self.flush(&map)?;
        }
        Ok(keys.len())
    }

    pub fn password_key(email: &str) -> String {
        format!("ipasl.password.{}", email.to_lowercase())
    }
}

/// Thin wrapper so we can hand isideload a `Box<dyn SideloadingStorage>`
/// while still using the same file.
pub struct SharedSecrets(pub std::sync::Arc<Secrets>);

impl SideloadingStorage for SharedSecrets {
    fn store(&self, key: &str, value: &str) -> Result<(), Report> {
        self.0.set(key, value).map_err(|e| report!("storage: {e:#}"))
    }
    fn retrieve(&self, key: &str) -> Result<Option<String>, Report> {
        self.0.get(key).map_err(|e| report!("storage: {e:#}"))
    }
    fn delete(&self, key: &str) -> Result<(), Report> {
        self.0.remove(key).map(|_| ()).map_err(|e| report!("storage: {e:#}"))
    }
}

// ---------------------------------------------------------------- config

#[derive(Serialize, Deserialize, Default, Clone)]
pub struct Config {
    #[serde(default)]
    pub accounts: Vec<String>,
    #[serde(default)]
    pub default_account: Option<String>,
    #[serde(default)]
    pub anisette: Option<String>,
    #[serde(default)]
    pub machine_name: Option<String>,
    /// remembered team per account (email -> team id)
    #[serde(default)]
    pub teams: BTreeMap<String, String>,
}

impl Config {
    fn path() -> Result<PathBuf> {
        Ok(ensure_home()?.join("config.json"))
    }
    pub fn load() -> Result<Self> {
        let p = Self::path()?;
        if !p.exists() {
            return Ok(Self::default());
        }
        Ok(serde_json::from_str(&std::fs::read_to_string(&p)?)
            .with_context(|| format!("{} is damaged", p.display()))?)
    }
    pub fn save(&self) -> Result<()> {
        write_private(&Self::path()?, serde_json::to_string_pretty(self)?.as_bytes())
    }
    pub fn add_account(&mut self, email: &str) {
        let e = email.to_lowercase();
        if !self.accounts.contains(&e) {
            self.accounts.push(e.clone());
        }
        if self.default_account.is_none() {
            self.default_account = Some(e);
        }
    }
}

// ---------------------------------------------------------------- installed apps

#[derive(Serialize, Deserialize, Clone, Default)]
pub struct TrackedApp {
    /// final bundle id on the device (with .TEAMID)
    pub bundle_id: String,
    pub original_bundle_id: String,
    pub name: String,
    pub version: String,
    pub account: String,
    pub team_id: String,
    pub udid: String,
    pub device_name: String,
    pub installed_at: i64,
    pub expires_at: i64,
    /// copy of the original ipa, used by `refresh`
    pub source: Option<String>,
    /// patch options used, re-applied on refresh
    #[serde(default)]
    pub patch: crate::patch::PatchOpts,
}

#[derive(Serialize, Deserialize, Default)]
pub struct AppsDb {
    #[serde(default)]
    pub apps: Vec<TrackedApp>,
}

impl AppsDb {
    fn path() -> Result<PathBuf> {
        Ok(ensure_home()?.join("apps.json"))
    }
    pub fn cache_dir() -> Result<PathBuf> {
        let d = ensure_home()?.join("apps");
        std::fs::create_dir_all(&d)?;
        Ok(d)
    }
    pub fn load() -> Result<Self> {
        let p = Self::path()?;
        if !p.exists() {
            return Ok(Self::default());
        }
        Ok(serde_json::from_str(&std::fs::read_to_string(&p)?).unwrap_or_default())
    }
    pub fn save(&self) -> Result<()> {
        write_private(&Self::path()?, serde_json::to_string_pretty(self)?.as_bytes())
    }
    pub fn upsert(&mut self, app: TrackedApp) {
        self.apps.retain(|a| !(a.bundle_id == app.bundle_id && a.udid == app.udid));
        self.apps.push(app);
    }
}
