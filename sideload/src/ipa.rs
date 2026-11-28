//! .ipa handling: unpack into a work dir, repack, read Info.plist, check what
#![allow(dead_code)]
//! usually makes an install fail (encrypted binary, no arm64, bad layout).

use std::fs::File;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use walkdir::WalkDir;

/// A scratch directory removed on drop (unless `keep` is set).
pub struct Work {
    pub dir: PathBuf,
    pub keep: bool,
}

impl Work {
    pub fn new(tag: &str) -> Result<Self> {
        let id = uuid::Uuid::new_v4().simple().to_string();
        let dir = std::env::temp_dir().join(format!("ipasl-{tag}-{}", &id[..8]));
        std::fs::create_dir_all(&dir)?;
        Ok(Self { dir, keep: false })
    }
}

impl Drop for Work {
    fn drop(&mut self) {
        if !self.keep {
            let _ = std::fs::remove_dir_all(&self.dir);
        }
    }
}

/// Unpack an .ipa (or copy an .app folder) into `work` and return the .app path.
pub fn unpack(src: &Path, work: &Path) -> Result<PathBuf> {
    if src.is_dir() {
        if src.extension().is_some_and(|e| e.eq_ignore_ascii_case("app")) {
            let dst = work.join("Payload").join(src.file_name().unwrap());
            copy_dir(src, &dst)?;
            return Ok(dst);
        }
        let payload = src.join("Payload");
        if payload.is_dir() {
            return unpack(&find_app(&payload)?, work);
        }
        bail!("{} is a folder but not an .app bundle", src.display());
    }
    let f = File::open(src).with_context(|| format!("can't open {}", src.display()))?;
    let mut z = zip::ZipArchive::new(f).with_context(|| format!("{} is not a valid .ipa (zip) file. A partial download?", src.display()))?;
    z.extract(work).context("failed to unpack the .ipa")?;
    let payload = work.join("Payload");
    if !payload.is_dir() {
        bail!("no Payload folder inside the .ipa");
    }
    find_app(&payload)
}

fn find_app(payload: &Path) -> Result<PathBuf> {
    let apps: Vec<PathBuf> = std::fs::read_dir(payload)?
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.is_dir() && p.extension().is_some_and(|e| e.eq_ignore_ascii_case("app")))
        .collect();
    match apps.len() {
        1 => Ok(apps.into_iter().next().unwrap()),
        0 => bail!("no .app inside Payload"),
        _ => bail!("several .app folders inside Payload"),
    }
}

pub fn copy_dir(src: &Path, dst: &Path) -> Result<()> {
    for e in WalkDir::new(src) {
        let e = e?;
        let rel = e.path().strip_prefix(src)?;
        let to = dst.join(rel);
        if e.file_type().is_dir() {
            std::fs::create_dir_all(&to)?;
        } else if e.file_type().is_file() {
            if let Some(p) = to.parent() {
                std::fs::create_dir_all(p)?;
            }
            std::fs::copy(e.path(), &to)?;
        }
    }
    Ok(())
}

/// Zip `<app>`'s parent Payload folder into an .ipa at `out`.
pub fn pack(app: &Path, out: &Path) -> Result<()> {
    // accept either Payload/X.app or the Payload folder itself
    let root = if app.file_name().is_some_and(|n| n == "Payload") { app.parent() } else { app.parent().and_then(|p| p.parent()) }
        .context("app is not inside Payload/")?;
    let tmp = out.with_extension("ipa.part");
    {
        let f = File::create(&tmp).with_context(|| format!("can't write {}", out.display()))?;
        let mut z = zip::ZipWriter::new(f);
        let opts = zip::write::SimpleFileOptions::default()
            .compression_method(zip::CompressionMethod::Deflated)
            .unix_permissions(0o755);
        let payload = root.join("Payload");
        let mut buf = Vec::new();
        for e in WalkDir::new(&payload).sort_by_file_name() {
            let e = e?;
            let rel = e.path().strip_prefix(root)?;
            let name = rel.to_string_lossy().replace('\\', "/");
            if e.file_type().is_dir() {
                if !name.is_empty() {
                    z.add_directory(format!("{name}/"), opts)?;
                }
            } else if e.file_type().is_file() {
                z.start_file(name, opts)?;
                buf.clear();
                File::open(e.path())?.read_to_end(&mut buf)?;
                z.write_all(&buf)?;
            }
        }
        z.finish()?;
    }
    std::fs::rename(&tmp, out)?;
    Ok(())
}

pub fn read_plist(app: &Path) -> Result<plist::Dictionary> {
    let p = app.join("Info.plist");
    let v = plist::Value::from_file(&p).with_context(|| format!("can't read {}", p.display()))?;
    v.into_dictionary().context("Info.plist is not a dictionary")
}

pub fn write_plist(app: &Path, d: &plist::Dictionary) -> Result<()> {
    plist::Value::Dictionary(d.clone())
        .to_file_xml(app.join("Info.plist"))
        .context("can't write Info.plist")
}

pub fn s<'a>(d: &'a plist::Dictionary, k: &str) -> &'a str {
    d.get(k).and_then(|v| v.as_string()).unwrap_or("")
}

pub fn executable(app: &Path) -> Result<PathBuf> {
    let d = read_plist(app)?;
    let exe = s(&d, "CFBundleExecutable");
    if exe.is_empty() {
        bail!("Info.plist has no CFBundleExecutable");
    }
    Ok(app.join(exe))
}

// ------------------------------------------------------------------ Mach-O checks

const LC_ENCRYPTION_INFO: u32 = 0x21;
const LC_ENCRYPTION_INFO_64: u32 = 0x2c;
const CPU_TYPE_ARM64: u32 = 0x0100_000c;

#[derive(Default, Debug)]
pub struct BinInfo {
    pub archs: Vec<String>,
    pub encrypted: bool,
}

fn arch_name(cpu: u32, sub: u32) -> String {
    match (cpu, sub & 0xff) {
        (CPU_TYPE_ARM64, 2) => "arm64e".into(),
        (CPU_TYPE_ARM64, _) => "arm64".into(),
        (12, _) => "armv7".into(),
        (0x0100_0007, _) => "x86_64".into(),
        (c, _) => format!("cpu{c:#x}"),
    }
}

pub fn bin_info(b: &[u8]) -> BinInfo {
    let le = |o: usize| b.get(o..o + 4).map(|x| u32::from_le_bytes([x[0], x[1], x[2], x[3]])).unwrap_or(0);
    let be = |o: usize| b.get(o..o + 4).map(|x| u32::from_be_bytes([x[0], x[1], x[2], x[3]])).unwrap_or(0);
    let mut out = BinInfo::default();
    let mut slices = vec![];
    match be(0) {
        0xcafe_babe => {
            for i in 0..be(4) as usize {
                let e = 8 + i * 20;
                slices.push((be(e + 8) as usize, be(e + 12) as usize));
            }
        }
        _ => slices.push((0, b.len())),
    }
    for (off, size) in slices {
        let Some(s) = b.get(off..(off + size).min(b.len())) else { continue };
        let l = |o: usize| s.get(o..o + 4).map(|x| u32::from_le_bytes([x[0], x[1], x[2], x[3]])).unwrap_or(0);
        let hdr = match l(0) {
            0xfeed_facf => 32,
            0xfeed_face => 28,
            _ => continue,
        };
        out.archs.push(arch_name(l(4), l(8)));
        let mut p = hdr;
        for _ in 0..l(16) {
            let cmd = l(p);
            let sz = l(p + 4) as usize;
            if (cmd == LC_ENCRYPTION_INFO || cmd == LC_ENCRYPTION_INFO_64) && l(p + 16) != 0 {
                out.encrypted = true;
            }
            if sz == 0 {
                break;
            }
            p += sz;
        }
    }
    let _ = le;
    out
}

/// Problems that would make the install fail or the app crash, found before we
/// spend an App ID on it.
pub fn check(app: &Path, device_version: Option<&str>, device_model: Option<&str>) -> Result<(Value, Vec<String>, Vec<String>)> {
    let d = read_plist(app)?;
    let mut errors = vec![];
    let mut warnings = vec![];
    let exe = executable(app)?;
    let bin = std::fs::read(&exe).with_context(|| format!("main executable {} is missing", exe.display()))?;
    let bi = bin_info(&bin);
    if bi.encrypted {
        errors.push("the main binary is FairPlay-encrypted (an App Store copy). It will crash on launch. Use a decrypted .ipa.".into());
    }
    if !bi.archs.iter().any(|a| a.starts_with("arm64")) {
        errors.push(format!("no arm64 code (archs: {}). This build is for the simulator or very old devices.", bi.archs.join(", ")));
    }
    let min_os = s(&d, "MinimumOSVersion").to_string();
    if let (Some(v), false) = (device_version, min_os.is_empty())
        && !v.is_empty()
        && crate::device::version_below(v, ver_major(&min_os), ver_minor(&min_os))
    {
        errors.push(format!("the app needs iOS {min_os}, the device has {v} (try --min-os {v} if you know it works)"));
    }
    let fam: Vec<i64> = d
        .get("UIDeviceFamily")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_signed_integer()).collect())
        .unwrap_or_default();
    if let Some(m) = device_model {
        let ipad = m.starts_with("iPad");
        if ipad && !fam.is_empty() && !fam.contains(&2) {
            warnings.push("iPhone-only app: it will run in a small window on the iPad".into());
        }
        if m.starts_with("iPhone") && !fam.is_empty() && !fam.contains(&1) {
            errors.push("iPad-only app (UIDeviceFamily has no iPhone)".into());
        }
    }
    if d.contains_key("UISupportedDevices") {
        warnings.push("UISupportedDevices limits the device models; --remove-supported-devices drops it".into());
    }
    let plugins = app.join("PlugIns");
    let n_ext = std::fs::read_dir(&plugins).map(|r| r.count()).unwrap_or(0);
    let n_ext2 = std::fs::read_dir(app.join("Extensions")).map(|r| r.count()).unwrap_or(0);
    if n_ext + n_ext2 > 0 {
        warnings.push(format!(
            "{} app extension(s). A free account gets 10 App IDs per week; they reuse the main App ID by default (--register-all-extensions to give each its own, --remove-extensions to drop them)",
            n_ext + n_ext2
        ));
    }
    if app.join("Watch").is_dir() {
        warnings.push("contains a Watch app (--remove-watch drops it and saves App IDs)".into());
    }
    let size: u64 = WalkDir::new(app).into_iter().filter_map(|e| e.ok()).filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum();
    let info = json!({
        "name": if s(&d, "CFBundleDisplayName").is_empty() { s(&d, "CFBundleName") } else { s(&d, "CFBundleDisplayName") },
        "bundle_id": s(&d, "CFBundleIdentifier"),
        "version": s(&d, "CFBundleShortVersionString"),
        "build": s(&d, "CFBundleVersion"),
        "min_os": min_os,
        "executable": s(&d, "CFBundleExecutable"),
        "archs": bi.archs,
        "encrypted": bi.encrypted,
        "device_family": fam,
        "extensions": n_ext + n_ext2,
        "watch_app": app.join("Watch").is_dir(),
        "frameworks": std::fs::read_dir(app.join("Frameworks")).map(|r| r.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned()).collect::<Vec<_>>()).unwrap_or_default(),
        "linked_dylibs": crate::macho::linked(&bin).unwrap_or_default(),
        "size_bytes": size,
        "file_sharing": d.get("UIFileSharingEnabled").and_then(|v| v.as_boolean()).unwrap_or(false),
        "url_schemes": d.get("CFBundleURLTypes").and_then(|v| v.as_array()).map(|a| a.iter()
            .filter_map(|t| t.as_dictionary()?.get("CFBundleURLSchemes")?.as_array().cloned())
            .flatten().filter_map(|x| x.as_string().map(String::from)).collect::<Vec<_>>()).unwrap_or_default(),
        "privacy": d.keys().filter(|k| k.starts_with("NS") && k.ends_with("UsageDescription")).cloned().collect::<Vec<_>>(),
    });
    Ok((info, errors, warnings))
}

pub fn ver_major(v: &str) -> u32 {
    v.split('.').next().and_then(|x| x.parse().ok()).unwrap_or(0)
}
pub fn ver_minor(v: &str) -> u32 {
    v.split('.').nth(1).and_then(|x| x.parse().ok()).unwrap_or(0)
}

/// Entitlements embedded in the code signature of the main binary (if signed).
pub fn entitlements(bin: &[u8]) -> Option<String> {
    let start = crate::device::find(bin, b"<?xml")?;
    let rest = &bin[start..];
    let end = crate::device::find(rest, b"</plist>")? + 8;
    let xml = String::from_utf8_lossy(&rest[..end]).into_owned();
    if xml.contains("application-identifier") || xml.contains("get-task-allow") || xml.contains("com.apple") {
        Some(xml)
    } else {
        None
    }
}

/// Download a URL into the cache (keyed by URL hash) unless it's already there.
pub async fn download(url: &str, force: bool) -> Result<PathBuf> {
    use sha2::{Digest, Sha256};
    let dir = crate::store::ensure_home()?.join("downloads");
    std::fs::create_dir_all(&dir)?;
    let hash = hex(&Sha256::digest(url.as_bytes())[..8]);
    let name = url.rsplit('/').next().unwrap_or("app.ipa").split('?').next().unwrap_or("app.ipa");
    let name = urldecode(name);
    let name = if name.to_lowercase().ends_with(".ipa") { name } else { format!("{name}.ipa") };
    let path = dir.join(format!("{hash}-{name}"));
    if path.exists() && !force {
        crate::util::say(format!("Using cached download {}", path.display()));
        return Ok(path);
    }
    crate::util::say(format!("Downloading {url}"));
    let client = reqwest::Client::builder().user_agent("ipasl").build()?;
    let mut r = client.get(url).send().await?.error_for_status()?;
    let total = r.content_length().unwrap_or(0);
    let tmp = path.with_extension("part");
    let mut f = File::create(&tmp)?;
    let mut got = 0u64;
    let mut last = 0.0;
    while let Some(chunk) = r.chunk().await? {
        f.write_all(&chunk)?;
        got += chunk.len() as u64;
        if total > 0 {
            let pct = got as f64 * 100.0 / total as f64;
            if pct - last >= 2.0 || got == total {
                crate::util::progress("download", pct);
                last = pct;
            }
        }
    }
    drop(f);
    if total > 0 && got != total {
        let _ = std::fs::remove_file(&tmp);
        bail!("download stopped at {got} of {total} bytes; try again");
    }
    // quick sanity check: must be a zip
    let mut head = [0u8; 2];
    File::open(&tmp)?.read_exact(&mut head).ok();
    if &head != b"PK" {
        let _ = std::fs::remove_file(&tmp);
        bail!("the server didn't return an .ipa (not a zip file). Is the link direct?");
    }
    std::fs::rename(&tmp, &path)?;
    Ok(path)
}

pub fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn urldecode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Some(Ok(v)) = s.get(i + 1..i + 3).map(|h| u8::from_str_radix(h, 16)) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(if b[i] == b'+' { b' ' } else { b[i] });
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

pub fn sha256_file(p: &Path) -> Result<String> {
    use sha2::{Digest, Sha256};
    let mut h = Sha256::new();
    let mut f = File::open(p)?;
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(hex(&h.finalize()))
}
