//! Minimal Mach-O editing: add a LC_LOAD_WEAK_DYLIB command so the app loads
//! an extra dylib (tweak injection). Works on thin and fat (universal) binaries.

use anyhow::{Result, bail};

const MH_MAGIC: u32 = 0xfeed_face;
const MH_MAGIC_64: u32 = 0xfeed_facf;
const FAT_MAGIC: u32 = 0xcafe_babe;
const FAT_MAGIC_64: u32 = 0xcafe_babf;
const LC_SEGMENT: u32 = 0x1;
const LC_SEGMENT_64: u32 = 0x19;
const LC_LOAD_DYLIB: u32 = 0xc;
const LC_LOAD_WEAK_DYLIB: u32 = 0x8000_0018;
const LC_REEXPORT_DYLIB: u32 = 0x8000_001f;
const LC_LAZY_LOAD_DYLIB: u32 = 0x20;
const LC_LOAD_UPWARD_DYLIB: u32 = 0x8000_0023;

fn le32(b: &[u8], o: usize) -> u32 {
    u32::from_le_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
}
fn be32(b: &[u8], o: usize) -> u32 {
    u32::from_be_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
}
fn be64(b: &[u8], o: usize) -> u64 {
    let mut a = [0u8; 8];
    a.copy_from_slice(&b[o..o + 8]);
    u64::from_be_bytes(a)
}
fn put32(b: &mut [u8], o: usize, v: u32) {
    b[o..o + 4].copy_from_slice(&v.to_le_bytes());
}

fn is_dylib_cmd(c: u32) -> bool {
    matches!(c, LC_LOAD_DYLIB | LC_LOAD_WEAK_DYLIB | LC_REEXPORT_DYLIB | LC_LAZY_LOAD_DYLIB | LC_LOAD_UPWARD_DYLIB)
}

/// Dylib paths a thin slice already links.
fn slice_dylibs(b: &[u8]) -> Result<Vec<String>> {
    let (hdr, _) = header_size(b)?;
    let ncmds = le32(b, 16) as usize;
    let mut off = hdr;
    let mut out = vec![];
    for _ in 0..ncmds {
        if off + 8 > b.len() {
            bail!("truncated load commands");
        }
        let cmd = le32(b, off);
        let size = le32(b, off + 4) as usize;
        if size < 8 || off + size > b.len() {
            bail!("bad load command size");
        }
        if is_dylib_cmd(cmd) {
            let name_off = le32(b, off + 8) as usize;
            if name_off < size {
                let s = &b[off + name_off..off + size];
                let end = s.iter().position(|&c| c == 0).unwrap_or(s.len());
                out.push(String::from_utf8_lossy(&s[..end]).into_owned());
            }
        }
        off += size;
    }
    Ok(out)
}

fn header_size(b: &[u8]) -> Result<(usize, bool)> {
    if b.len() < 28 {
        bail!("file too small to be Mach-O");
    }
    match le32(b, 0) {
        MH_MAGIC_64 => Ok((32, true)),
        MH_MAGIC => Ok((28, false)),
        m => bail!("not a little-endian Mach-O (magic {m:#x})"),
    }
}

/// Smallest file offset of any section/segment data: new load commands must fit before it.
fn first_data_offset(b: &[u8]) -> Result<usize> {
    let (hdr, is64) = header_size(b)?;
    let ncmds = le32(b, 16) as usize;
    let mut off = hdr;
    let mut min = b.len();
    for _ in 0..ncmds {
        let cmd = le32(b, off);
        let size = le32(b, off + 4) as usize;
        if is64 && cmd == LC_SEGMENT_64 {
            let nsects = le32(b, off + 64) as usize;
            for i in 0..nsects {
                let s = off + 72 + i * 80;
                let so = le32(b, s + 48) as usize;
                if so != 0 {
                    min = min.min(so);
                }
            }
        } else if !is64 && cmd == LC_SEGMENT {
            let nsects = le32(b, off + 48) as usize;
            for i in 0..nsects {
                let s = off + 56 + i * 68;
                let so = le32(b, s + 40) as usize;
                if so != 0 {
                    min = min.min(so);
                }
            }
        }
        off += size;
    }
    Ok(min)
}

fn inject_slice(b: &mut [u8], path: &str) -> Result<bool> {
    if slice_dylibs(b)?.iter().any(|p| p == path) {
        return Ok(false);
    }
    let (hdr, _) = header_size(b)?;
    let ncmds = le32(b, 16);
    let sizeofcmds = le32(b, 20) as usize;
    let name_len = path.len() + 1;
    let cmdsize = (24 + name_len + 7) & !7;
    let at = hdr + sizeofcmds;
    let limit = first_data_offset(b)?;
    if at + cmdsize > limit {
        bail!("no free space in the Mach-O header for another load command ({} bytes needed, {} free)", cmdsize, limit.saturating_sub(at));
    }
    if b[at..at + cmdsize].iter().any(|&c| c != 0) {
        bail!("header padding is not empty; refusing to overwrite it");
    }
    let mut cmd = vec![0u8; cmdsize];
    put32(&mut cmd, 0, LC_LOAD_WEAK_DYLIB);
    put32(&mut cmd, 4, cmdsize as u32);
    put32(&mut cmd, 8, 24); // name offset
    put32(&mut cmd, 12, 2); // timestamp
    put32(&mut cmd, 16, 0x1_0000); // current version 1.0.0
    put32(&mut cmd, 20, 0x1_0000); // compatibility version
    cmd[24..24 + path.len()].copy_from_slice(path.as_bytes());
    b[at..at + cmdsize].copy_from_slice(&cmd);
    put32(b, 16, ncmds + 1);
    put32(b, 20, (sizeofcmds + cmdsize) as u32);
    Ok(true)
}

/// (offset, size) of each architecture slice; one entry covering the file for thin binaries.
fn slices(b: &[u8]) -> Result<Vec<(usize, usize)>> {
    if b.len() < 8 {
        bail!("file too small");
    }
    match be32(b, 0) {
        FAT_MAGIC => {
            let n = be32(b, 4) as usize;
            Ok((0..n).map(|i| {
                let e = 8 + i * 20;
                (be32(b, e + 8) as usize, be32(b, e + 12) as usize)
            }).collect())
        }
        FAT_MAGIC_64 => {
            let n = be32(b, 4) as usize;
            Ok((0..n).map(|i| {
                let e = 8 + i * 32;
                (be64(b, e + 8) as usize, be64(b, e + 16) as usize)
            }).collect())
        }
        _ => Ok(vec![(0, b.len())]),
    }
}

/// Add `load_path` (e.g. `@executable_path/Frameworks/Tweak.dylib`) to every slice.
/// Returns false if it was already there.
pub fn inject(bin: &mut [u8], load_path: &str) -> Result<bool> {
    let mut changed = false;
    for (off, size) in slices(bin)? {
        if off + size > bin.len() {
            bail!("fat header points outside the file");
        }
        changed |= inject_slice(&mut bin[off..off + size], load_path)?;
    }
    Ok(changed)
}

fn rename_slice(b: &mut [u8], f: &dyn Fn(&str) -> Option<String>) -> Result<usize> {
    let (hdr, _) = header_size(b)?;
    let ncmds = le32(b, 16) as usize;
    let mut off = hdr;
    let mut n = 0;
    for _ in 0..ncmds {
        let cmd = le32(b, off);
        let size = le32(b, off + 4) as usize;
        if is_dylib_cmd(cmd) {
            let name_off = le32(b, off + 8) as usize;
            let s = &b[off + name_off..off + size];
            let end = s.iter().position(|&c| c == 0).unwrap_or(s.len());
            let old = String::from_utf8_lossy(&s[..end]).into_owned();
            if let Some(new) = f(&old) {
                let room = size - name_off;
                if new.len() + 1 > room {
                    bail!("can't relink {old} -> {new}: the new path is longer than the slot ({room} bytes)");
                }
                let slot = &mut b[off + name_off..off + size];
                slot.fill(0);
                slot[..new.len()].copy_from_slice(new.as_bytes());
                n += 1;
            }
        }
        off += size;
    }
    Ok(n)
}

/// Rewrite linked dylib paths in place (`install_name_tool -change`, limited to
/// paths that fit the existing load command). Returns how many were changed.
pub fn rename_dylibs(bin: &mut [u8], f: &dyn Fn(&str) -> Option<String>) -> Result<usize> {
    let mut n = 0;
    for (off, size) in slices(bin)? {
        n += rename_slice(&mut bin[off..off + size], f)?;
    }
    Ok(n)
}

pub fn is_macho(b: &[u8]) -> bool {
    b.len() >= 4 && matches!(u32::from_be_bytes([b[0], b[1], b[2], b[3]]), 0xcafe_babe | 0xcffa_edfe | 0xcefa_edfe)
}

/// Linked dylibs of the first slice (for `ipasl info`).
pub fn linked(bin: &[u8]) -> Result<Vec<String>> {
    let (off, size) = slices(bin)?.first().copied().unwrap_or((0, bin.len()));
    slice_dylibs(&bin[off..off + size])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fake() -> Vec<u8> {
        // 64-bit header, one LC_SEGMENT_64 with one section whose data starts at 0x400
        let mut b = vec![0u8; 0x1000];
        put32(&mut b, 0, MH_MAGIC_64);
        put32(&mut b, 16, 1);
        put32(&mut b, 20, 72 + 80);
        put32(&mut b, 32, LC_SEGMENT_64);
        put32(&mut b, 36, 72 + 80);
        put32(&mut b, 32 + 64, 1);
        put32(&mut b, 32 + 72 + 48, 0x400);
        b
    }

    #[test]
    fn adds_once() {
        let mut b = fake();
        assert!(inject(&mut b, "@executable_path/Frameworks/x.dylib").unwrap());
        assert!(!inject(&mut b, "@executable_path/Frameworks/x.dylib").unwrap());
        assert_eq!(linked(&b).unwrap(), vec!["@executable_path/Frameworks/x.dylib"]);
        assert_eq!(le32(&b, 16), 2);
    }
}
