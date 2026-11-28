//! Pull tweak dylibs (and bundled frameworks) out of a jailbreak .deb so they
//! can be injected into an app. Handles rootful and rootless layouts and
//! data.tar.{gz,xz,lzma,zst,} payloads.

use std::io::{Cursor, Read};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};

fn ar_members(b: &[u8]) -> Result<Vec<(String, &[u8])>> {
    if !b.starts_with(b"!<arch>\n") {
        bail!("not a .deb (ar archive)");
    }
    let mut out = vec![];
    let mut p = 8;
    while p + 60 <= b.len() {
        let h = &b[p..p + 60];
        let name = String::from_utf8_lossy(&h[0..16]).trim().trim_end_matches('/').to_string();
        let size: usize = String::from_utf8_lossy(&h[48..58]).trim().parse().context("bad ar header")?;
        let start = p + 60;
        let end = (start + size).min(b.len());
        out.push((name, &b[start..end]));
        p = end + (size & 1);
    }
    Ok(out)
}

fn decompress(name: &str, data: &[u8]) -> Result<Vec<u8>> {
    let mut out = vec![];
    if name.ends_with(".gz") {
        flate2::read::GzDecoder::new(data).read_to_end(&mut out)?;
    } else if name.ends_with(".xz") {
        lzma_rs::xz_decompress(&mut Cursor::new(data), &mut out).map_err(|e| anyhow::anyhow!("xz: {e:?}"))?;
    } else if name.ends_with(".lzma") {
        lzma_rs::lzma_decompress(&mut Cursor::new(data), &mut out).map_err(|e| anyhow::anyhow!("lzma: {e:?}"))?;
    } else if name.ends_with(".zst") {
        let mut d = ruzstd::decoding::StreamingDecoder::new(Cursor::new(data)).map_err(|e| anyhow::anyhow!("zstd: {e}"))?;
        d.read_to_end(&mut out)?;
    } else if name.ends_with(".tar") {
        out = data.to_vec();
    } else {
        bail!("unknown .deb payload {name}");
    }
    Ok(out)
}

pub struct Extracted {
    pub dylibs: Vec<PathBuf>,
    pub frameworks: Vec<PathBuf>,
    pub bundles: Vec<PathBuf>,
}

/// Unpack the interesting parts of `deb` into `into`.
pub fn extract(deb: &Path, into: &Path) -> Result<Extracted> {
    let raw = std::fs::read(deb).with_context(|| format!("can't read {}", deb.display()))?;
    let members = ar_members(&raw)?;
    let (name, data) = members
        .iter()
        .find(|(n, _)| n.starts_with("data.tar"))
        .context("no data.tar in the .deb")?;
    let tar_bytes = decompress(name, data)?;
    let mut ar = tar::Archive::new(Cursor::new(tar_bytes));
    let root = into.join("deb");
    std::fs::create_dir_all(&root)?;
    ar.unpack(&root).context("can't unpack data.tar")?;

    let mut ex = Extracted { dylibs: vec![], frameworks: vec![], bundles: vec![] };
    for e in walkdir::WalkDir::new(&root).into_iter().filter_map(|e| e.ok()) {
        let p = e.path();
        let s = p.to_string_lossy().replace('\\', "/");
        if e.file_type().is_file()
            && s.ends_with(".dylib")
            && s.contains("/MobileSubstrate/DynamicLibraries/")
        {
            ex.dylibs.push(p.to_path_buf());
        } else if e.file_type().is_dir() && s.ends_with(".framework") && s.contains("/Library/Frameworks/") {
            ex.frameworks.push(p.to_path_buf());
        } else if e.file_type().is_dir() && s.ends_with(".bundle") && s.contains("/Library/Application Support/") {
            ex.bundles.push(p.to_path_buf());
        }
    }
    if ex.dylibs.is_empty() {
        // some debs ship the dylib in usr/lib or elsewhere
        for e in walkdir::WalkDir::new(&root).into_iter().filter_map(|e| e.ok()) {
            if e.file_type().is_file() && e.path().extension().is_some_and(|x| x == "dylib") {
                ex.dylibs.push(e.path().to_path_buf());
            }
        }
    }
    if ex.dylibs.is_empty() && ex.frameworks.is_empty() {
        bail!("{} has no dylib or framework to inject", deb.display());
    }
    Ok(ex)
}
