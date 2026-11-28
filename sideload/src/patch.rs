//! Changes made to an unpacked .app before signing: name, icon, bundle id,
#![allow(dead_code)]
//! clones, tweak injection, trimming extensions, Info.plist edits.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use clap::Args;
use serde::{Deserialize, Serialize};

use crate::ipa;

#[derive(Args, Serialize, Deserialize, Default, Clone, Debug)]
pub struct PatchOpts {
    /// New name under the icon on the home screen
    #[arg(long)]
    #[serde(default)]
    pub name: Option<String>,
    /// New icon: a PNG/JPEG picture (square works best, any size)
    #[arg(long, value_name = "IMAGE")]
    #[serde(default)]
    pub icon: Option<String>,
    /// New bundle id (extensions are renamed to match)
    #[arg(long)]
    #[serde(default)]
    pub bundle_id: Option<String>,
    /// Install a second copy next to the original: adds .TAG to the bundle id and TAG to the name
    #[arg(long, value_name = "TAG")]
    #[serde(default)]
    pub clone: Option<String>,
    /// Inject a tweak: .dylib, .framework folder or jailbreak .deb (repeatable)
    #[arg(long, value_name = "FILE")]
    #[serde(default)]
    pub inject: Vec<String>,
    /// CydiaSubstrate/ElleKit to bundle for injected tweaks (.dylib or .framework)
    #[arg(long, value_name = "FILE")]
    #[serde(default)]
    pub substrate: Option<String>,
    /// Drop all app extensions (widgets, share sheets...). Saves App IDs
    #[arg(long)]
    #[serde(default)]
    pub remove_extensions: bool,
    /// Drop the bundled Apple Watch app
    #[arg(long)]
    #[serde(default)]
    pub remove_watch: bool,
    /// Remove the UISupportedDevices list (lets the app install on any model)
    #[arg(long)]
    #[serde(default)]
    pub remove_supported_devices: bool,
    /// Lower MinimumOSVersion (the app may still crash if it really needs the newer iOS)
    #[arg(long, value_name = "VERSION")]
    #[serde(default)]
    pub min_os: Option<String>,
    /// Show the app's Documents folder in the Files app and Finder/iTunes
    #[arg(long)]
    #[serde(default)]
    pub file_sharing: bool,
    /// Change the version string shown in Settings
    #[arg(long = "set-version", value_name = "VERSION")]
    #[serde(default)]
    pub set_version: Option<String>,
    /// Set any Info.plist key: KEY=VALUE (true/false/numbers are typed; repeatable)
    #[arg(long = "plist", value_name = "KEY=VALUE")]
    #[serde(default)]
    pub plist: Vec<String>,
    /// Remove an Info.plist key (repeatable)
    #[arg(long = "plist-remove", value_name = "KEY")]
    #[serde(default)]
    pub plist_remove: Vec<String>,
    /// Ask for the increased memory limit entitlement (emulators, games)
    #[arg(long)]
    #[serde(default)]
    pub increased_memory: bool,
    /// Give every extension its own App ID instead of reusing the main one
    #[arg(long)]
    #[serde(default)]
    pub register_all_extensions: bool,
    /// Remove a bundled framework or plugin by name (repeatable), e.g. --remove-bundle Analytics.framework
    #[arg(long = "remove-bundle", value_name = "NAME")]
    #[serde(default)]
    pub remove_bundle: Vec<String>,
}

impl PatchOpts {
    pub fn is_empty(&self) -> bool {
        self.name.is_none()
            && self.icon.is_none()
            && self.bundle_id.is_none()
            && self.clone.is_none()
            && self.inject.is_empty()
            && !self.remove_extensions
            && !self.remove_watch
            && !self.remove_supported_devices
            && self.min_os.is_none()
            && !self.file_sharing
            && self.set_version.is_none()
            && self.plist.is_empty()
            && self.plist_remove.is_empty()
            && self.remove_bundle.is_empty()
    }
}

fn typed(v: &str) -> plist::Value {
    match v {
        "true" | "YES" | "yes" => plist::Value::Boolean(true),
        "false" | "NO" | "no" => plist::Value::Boolean(false),
        _ => {
            if let Ok(i) = v.parse::<i64>() {
                plist::Value::Integer(i.into())
            } else if let Ok(f) = v.parse::<f64>()
                && v.contains('.')
                && v.matches('.').count() == 1
                && !v.starts_with('.')
            {
                // "1.2" stays a string: version-like strings are far more common than reals
                let _ = f;
                plist::Value::String(v.to_string())
            } else {
                plist::Value::String(v.to_string())
            }
        }
    }
}

/// Info.plist files of nested bundles (extensions, watch app and its extensions).
fn nested_plists(app: &Path) -> Vec<PathBuf> {
    walkdir::WalkDir::new(app)
        .min_depth(2)
        .into_iter()
        .filter_map(|e| e.ok())
        .filter(|e| e.file_name() == "Info.plist")
        .filter(|e| {
            e.path()
                .parent()
                .and_then(|p| p.extension())
                .is_some_and(|x| x == "appex" || x == "app")
        })
        .map(|e| e.into_path())
        .collect()
}

fn rename_ids(app: &Path, old: &str, new: &str) -> Result<usize> {
    let mut n = 0;
    for p in nested_plists(app) {
        let mut v = plist::Value::from_file(&p)?;
        let Some(d) = v.as_dictionary_mut() else { continue };
        let mut changed = false;
        for key in ["CFBundleIdentifier", "WKCompanionAppBundleIdentifier"] {
            if let Some(id) = d.get(key).and_then(|x| x.as_string()).map(String::from)
                && let Some(rest) = id.strip_prefix(old)
            {
                d.insert(key.into(), format!("{new}{rest}").into());
                changed = true;
            }
        }
        if let Some(ext) = d.get_mut("NSExtension").and_then(|x| x.as_dictionary_mut())
            && let Some(attrs) = ext.get_mut("NSExtensionAttributes").and_then(|x| x.as_dictionary_mut())
            && let Some(id) = attrs.get("WKAppBundleIdentifier").and_then(|x| x.as_string()).map(String::from)
            && let Some(rest) = id.strip_prefix(old)
        {
            attrs.insert("WKAppBundleIdentifier".into(), format!("{new}{rest}").into());
            changed = true;
        }
        if changed {
            v.to_file_xml(&p)?;
            n += 1;
        }
    }
    Ok(n)
}

fn set_icon(app: &Path, img: &Path, info: &mut plist::Dictionary) -> Result<()> {
    let src = image::open(img).with_context(|| format!("can't read the picture {}", img.display()))?;
    // crop to a centered square so it isn't stretched
    let (w, h) = (src.width(), src.height());
    let side = w.min(h);
    let sq = src.crop_imm((w - side) / 2, (h - side) / 2, side, side).to_rgb8();
    // iOS ignores alpha on icons and shows black; flattening to RGB avoids that
    let sizes: &[(&str, u32)] = &[
        ("ipaslIcon60x60@2x.png", 120),
        ("ipaslIcon60x60@3x.png", 180),
        ("ipaslIcon76x76@2x~ipad.png", 152),
        ("ipaslIcon83.5x83.5@2x~ipad.png", 167),
        ("ipaslIcon40x40@2x.png", 80),
        ("ipaslIcon40x40@3x.png", 120),
    ];
    for (name, px) in sizes {
        let r = image::imageops::resize(&sq, *px, *px, image::imageops::FilterType::Lanczos3);
        r.save(app.join(name)).with_context(|| format!("can't write {name}"))?;
    }
    let primary = |files: &[&str]| {
        let mut d = plist::Dictionary::new();
        d.insert(
            "CFBundleIconFiles".into(),
            plist::Value::Array(files.iter().map(|s| plist::Value::String(s.to_string())).collect()),
        );
        d.insert("UIPrerenderedIcon".into(), false.into());
        let mut icons = plist::Dictionary::new();
        icons.insert("CFBundlePrimaryIcon".into(), d.into());
        icons
    };
    // dropping CFBundleIconName makes iOS stop using the asset catalog icon
    info.remove("CFBundleIconName");
    info.remove("CFBundleIconFile");
    info.insert("CFBundleIconFiles".into(), plist::Value::Array(vec!["ipaslIcon60x60".into()]));
    info.insert("CFBundleIcons".into(), primary(&["ipaslIcon60x60", "ipaslIcon40x40"]).into());
    info.insert("CFBundleIcons~ipad".into(), primary(&["ipaslIcon60x60", "ipaslIcon76x76", "ipaslIcon83.5x83.5"]).into());
    Ok(())
}

const SUBSTRATE_PATHS: &[(&str, &str)] = &[
    ("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate", "@rpath/CydiaSubstrate.framework/CydiaSubstrate"),
    ("/var/jb/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate", "@rpath/CydiaSubstrate.framework/CydiaSubstrate"),
    ("/usr/lib/libsubstrate.dylib", "@rpath/libsubstrate.dylib"),
    ("/var/jb/usr/lib/libsubstrate.dylib", "@rpath/libsubstrate.dylib"),
    ("/usr/lib/libellekit.dylib", "@rpath/libsubstrate.dylib"),
    ("/var/jb/usr/lib/libellekit.dylib", "@rpath/libsubstrate.dylib"),
    ("/usr/lib/libsubstitute.dylib", "@rpath/libsubstrate.dylib"),
    ("/var/jb/usr/lib/libsubstitute.dylib", "@rpath/libsubstrate.dylib"),
];

/// Relink a tweak's substrate dependency to the copy bundled in Frameworks.
fn relink_tweak(path: &Path) -> Result<bool> {
    let mut b = std::fs::read(path)?;
    let mut needs = false;
    let n = crate::macho::rename_dylibs(&mut b, &|old| {
        SUBSTRATE_PATHS.iter().find(|(o, _)| *o == old).map(|(_, n)| n.to_string())
    })?;
    for l in crate::macho::linked(&b).unwrap_or_default() {
        if l.contains("CydiaSubstrate") || l.contains("libsubstrate") {
            needs = true;
        }
    }
    if n > 0 {
        std::fs::write(path, &b)?;
    }
    Ok(needs)
}

fn bundle_substrate(app: &Path, src: &Path, log: &mut Vec<String>) -> Result<()> {
    let fw = app.join("Frameworks");
    std::fs::create_dir_all(&fw)?;
    let (dylib_src, is_fw) = if src.is_dir() {
        let exe = src.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
        (src.join(&exe), true)
    } else {
        (src.to_path_buf(), false)
    };
    if !dylib_src.is_file() {
        bail!("substrate {} not found", dylib_src.display());
    }
    let cs = fw.join("CydiaSubstrate.framework");
    std::fs::create_dir_all(&cs)?;
    if is_fw {
        ipa::copy_dir(src, &cs)?;
        let exe = src.file_stem().unwrap().to_string_lossy().into_owned();
        if exe != "CydiaSubstrate" {
            std::fs::rename(cs.join(&exe), cs.join("CydiaSubstrate"))?;
        }
    } else {
        std::fs::copy(&dylib_src, cs.join("CydiaSubstrate"))?;
    }
    if !cs.join("Info.plist").exists() {
        let mut d = plist::Dictionary::new();
        for (k, v) in [
            ("CFBundleIdentifier", "com.ipasl.substrate"),
            ("CFBundleExecutable", "CydiaSubstrate"),
            ("CFBundleName", "CydiaSubstrate"),
            ("CFBundlePackageType", "FMWK"),
            ("CFBundleShortVersionString", "1.0"),
            ("CFBundleVersion", "1"),
        ] {
            d.insert(k.into(), v.into());
        }
        plist::Value::Dictionary(d).to_file_xml(cs.join("Info.plist"))?;
    }
    std::fs::copy(cs.join("CydiaSubstrate"), fw.join("libsubstrate.dylib"))?;
    log.push(format!("bundled substrate from {}", src.display()));
    Ok(())
}

fn inject_dylib(app: &Path, exe: &mut Vec<u8>, dylib: &Path, log: &mut Vec<String>) -> Result<bool> {
    let fw = app.join("Frameworks");
    std::fs::create_dir_all(&fw)?;
    let name = dylib.file_name().context("bad dylib path")?.to_string_lossy().into_owned();
    let dst = fw.join(&name);
    std::fs::copy(dylib, &dst)?;
    let needs_substrate = relink_tweak(&dst)?;
    let load = format!("@executable_path/Frameworks/{name}");
    if crate::macho::inject(exe, &load)? {
        log.push(format!("injected {name}"));
    }
    Ok(needs_substrate)
}

fn inject_framework(app: &Path, exe: &mut Vec<u8>, src: &Path, log: &mut Vec<String>) -> Result<bool> {
    let fname = src.file_name().context("bad framework path")?.to_string_lossy().into_owned();
    let dst = app.join("Frameworks").join(&fname);
    ipa::copy_dir(src, &dst)?;
    let bin_name = plist::Value::from_file(dst.join("Info.plist"))
        .ok()
        .and_then(|v| v.as_dictionary().and_then(|d| d.get("CFBundleExecutable")).and_then(|x| x.as_string()).map(String::from))
        .unwrap_or_else(|| fname.trim_end_matches(".framework").to_string());
    let needs = relink_tweak(&dst.join(&bin_name)).unwrap_or(false);
    let load = format!("@executable_path/Frameworks/{fname}/{bin_name}");
    if crate::macho::inject(exe, &load)? {
        log.push(format!("injected {fname}"));
    }
    Ok(needs)
}

/// Apply everything to the unpacked app. Returns a list of what changed.
pub fn apply(app: &Path, o: &PatchOpts, work: &Path) -> Result<Vec<String>> {
    let mut log = vec![];
    let mut info = ipa::read_plist(app)?;
    let orig_id = ipa::s(&info, "CFBundleIdentifier").to_string();

    // ---- bundle id / clone
    let mut new_id = o.bundle_id.clone();
    if let Some(tag) = &o.clone {
        let tag_id: String = tag.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '-').collect();
        if tag_id.is_empty() {
            bail!("--clone needs a tag with letters or digits");
        }
        new_id = Some(format!("{}.{}", new_id.as_deref().unwrap_or(&orig_id), tag_id));
    }
    if let Some(id) = &new_id
        && id != &orig_id
    {
        if !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-') {
            bail!("bundle id '{id}' may only contain letters, digits, '.' and '-'");
        }
        info.insert("CFBundleIdentifier".into(), id.clone().into());
        let n = rename_ids(app, &orig_id, id)?;
        log.push(format!("bundle id {orig_id} -> {id}{}", if n > 0 { format!(" (+{n} nested)") } else { String::new() }));
    }

    // ---- name
    let mut name = o.name.clone();
    if name.is_none()
        && let Some(tag) = &o.clone
    {
        let cur = if ipa::s(&info, "CFBundleDisplayName").is_empty() { ipa::s(&info, "CFBundleName") } else { ipa::s(&info, "CFBundleDisplayName") };
        name = Some(format!("{cur} {tag}"));
    }
    if let Some(n) = &name {
        info.insert("CFBundleDisplayName".into(), n.clone().into());
        info.insert("CFBundleName".into(), n.clone().into());
        // localized names override the plist; patch them too
        for e in std::fs::read_dir(app)?.filter_map(|e| e.ok()) {
            let p = e.path();
            if p.extension().is_some_and(|x| x == "lproj") {
                let strings = p.join("InfoPlist.strings");
                if strings.exists() {
                    patch_strings(&strings, n)?;
                }
            }
        }
        log.push(format!("name -> {n}"));
    }

    // ---- icon
    if let Some(icon) = &o.icon {
        set_icon(app, Path::new(icon), &mut info)?;
        log.push("new icon".into());
    }

    // ---- trimming
    if o.remove_extensions {
        for d in ["PlugIns", "Extensions"] {
            if app.join(d).is_dir() {
                std::fs::remove_dir_all(app.join(d))?;
                log.push(format!("removed {d}/"));
            }
        }
    }
    if o.remove_watch {
        for d in ["Watch", "com.apple.WatchPlaceholder"] {
            if app.join(d).is_dir() {
                std::fs::remove_dir_all(app.join(d))?;
                log.push(format!("removed {d}/"));
            }
        }
    }
    for b in &o.remove_bundle {
        let mut done = false;
        for dir in ["Frameworks", "PlugIns", "Extensions", ""] {
            let p = if dir.is_empty() { app.join(b) } else { app.join(dir).join(b) };
            if p.exists() {
                if p.is_dir() { std::fs::remove_dir_all(&p)?; } else { std::fs::remove_file(&p)?; }
                log.push(format!("removed {}", p.strip_prefix(app).unwrap_or(&p).display()));
                done = true;
                break;
            }
        }
        if !done {
            bail!("--remove-bundle: {b} not found in the app");
        }
    }
    if o.remove_supported_devices && info.remove("UISupportedDevices").is_some() {
        log.push("removed UISupportedDevices".into());
    }
    if let Some(v) = &o.min_os {
        info.insert("MinimumOSVersion".into(), v.clone().into());
        log.push(format!("MinimumOSVersion -> {v}"));
    }
    if o.file_sharing {
        info.insert("UIFileSharingEnabled".into(), true.into());
        info.insert("LSSupportsOpeningDocumentsInPlace".into(), true.into());
        log.push("file sharing on".into());
    }
    if let Some(v) = &o.set_version {
        info.insert("CFBundleShortVersionString".into(), v.clone().into());
        log.push(format!("version -> {v}"));
    }
    for kv in &o.plist {
        let (k, v) = kv.split_once('=').with_context(|| format!("--plist wants KEY=VALUE, got '{kv}'"))?;
        info.insert(k.trim().into(), typed(v.trim()));
        log.push(format!("{} = {}", k.trim(), v.trim()));
    }
    for k in &o.plist_remove {
        if info.remove(k).is_some() {
            log.push(format!("removed key {k}"));
        }
    }
    ipa::write_plist(app, &info)?;

    // ---- injection
    if !o.inject.is_empty() {
        let exe_path = ipa::executable(app)?;
        let mut exe = std::fs::read(&exe_path)?;
        let mut needs_substrate = false;
        for item in &o.inject {
            let p = Path::new(item);
            let low = item.to_lowercase();
            if low.ends_with(".deb") {
                let ex = crate::deb::extract(p, &work.join(format!("deb{}", log.len())))?;
                for f in &ex.frameworks {
                    let fname = f.file_name().unwrap().to_string_lossy().into_owned();
                    if fname == "CydiaSubstrate.framework" {
                        continue;
                    }
                    ipa::copy_dir(f, &app.join("Frameworks").join(&fname))?;
                    log.push(format!("bundled {fname}"));
                }
                for b in &ex.bundles {
                    let bname = b.file_name().unwrap().to_string_lossy().into_owned();
                    ipa::copy_dir(b, &app.join(&bname))?;
                    log.push(format!("bundled {bname}"));
                }
                for d in &ex.dylibs {
                    needs_substrate |= inject_dylib(app, &mut exe, d, &mut log)?;
                }
            } else if p.is_dir() && low.trim_end_matches(['/', '\\']).ends_with(".framework") {
                needs_substrate |= inject_framework(app, &mut exe, p, &mut log)?;
            } else if p.is_file() {
                let head = std::fs::read(p)?;
                if !crate::macho::is_macho(&head) {
                    bail!("{item} is not a Mach-O dylib");
                }
                needs_substrate |= inject_dylib(app, &mut exe, p, &mut log)?;
            } else {
                bail!("can't inject {item}: not found");
            }
        }
        std::fs::write(&exe_path, &exe)?;
        if needs_substrate {
            match &o.substrate {
                Some(s) => bundle_substrate(app, Path::new(s), &mut log)?,
                None => log.push(
                    "WARNING: a tweak needs CydiaSubstrate. Pass --substrate <ElleKit or CydiaSubstrate> or it will not load".into(),
                ),
            }
        }
    }
    Ok(log)
}

/// Replace CFBundleDisplayName/CFBundleName in a (possibly binary) .strings file.
fn patch_strings(p: &Path, name: &str) -> Result<()> {
    if let Ok(v) = plist::Value::from_file(p)
        && let Some(mut d) = v.into_dictionary()
    {
        let mut changed = false;
        for k in ["CFBundleDisplayName", "CFBundleName"] {
            if d.contains_key(k) {
                d.insert(k.into(), name.into());
                changed = true;
            }
        }
        if changed {
            plist::Value::Dictionary(d).to_file_xml(p)?;
        }
        return Ok(());
    }
    // old-style text .strings ("key" = "value";) — plist crate can't read it, so edit lines
    let raw = std::fs::read(p)?;
    let txt = if raw.starts_with(&[0xff, 0xfe]) {
        let u: Vec<u16> = raw[2..].chunks(2).map(|c| u16::from_le_bytes([c[0], *c.get(1).unwrap_or(&0)])).collect();
        String::from_utf16_lossy(&u)
    } else {
        String::from_utf8_lossy(&raw).into_owned()
    };
    let esc = name.replace('\\', "\\\\").replace('"', "\\\"");
    let out: Vec<String> = txt
        .lines()
        .map(|l| {
            let t = l.trim_start();
            if t.starts_with("\"CFBundleDisplayName\"") || t.starts_with("CFBundleDisplayName") {
                format!("\"CFBundleDisplayName\" = \"{esc}\";")
            } else if t.starts_with("\"CFBundleName\"") || t.starts_with("CFBundleName") {
                format!("\"CFBundleName\" = \"{esc}\";")
            } else {
                l.to_string()
            }
        })
        .collect();
    std::fs::write(p, out.join("\n"))?;
    Ok(())
}
