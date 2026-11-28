//! Small helpers shared by every command: error conversion, output mode,
#![allow(dead_code)]
//! stdin line reading, dates.

use std::io::{BufRead, Write};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};

use anyhow::{Result, anyhow};
use serde_json::{Value, json};

static JSON: AtomicBool = AtomicBool::new(false);
static QUIET: AtomicBool = AtomicBool::new(false);

pub fn set_json(on: bool) {
    JSON.store(on, Ordering::Relaxed);
}
pub fn json_mode() -> bool {
    JSON.load(Ordering::Relaxed)
}
pub fn set_quiet(on: bool) {
    QUIET.store(on, Ordering::Relaxed);
}

/// isideload returns `rootcause::Report`; turn it into anyhow with the whole chain.
pub trait RcExt<T> {
    fn rc(self) -> Result<T>;
}
impl<T> RcExt<T> for std::result::Result<T, rootcause::Report> {
    fn rc(self) -> Result<T> {
        self.map_err(|e| anyhow!("{}", format!("{e}").trim_end()))
    }
}

/// Human-readable status line (stderr in json mode, so stdout stays machine readable).
pub fn say(msg: impl AsRef<str>) {
    if QUIET.load(Ordering::Relaxed) {
        return;
    }
    if json_mode() {
        event("log", json!({ "message": msg.as_ref() }));
    } else {
        eprintln!("{}", msg.as_ref());
    }
}

/// One JSON line on stdout: {"event": name, ...fields}
pub fn event(name: &str, fields: Value) {
    if !json_mode() {
        return;
    }
    let mut obj = match fields {
        Value::Object(m) => m,
        other => {
            let mut m = serde_json::Map::new();
            m.insert("data".into(), other);
            m
        }
    };
    obj.insert("event".into(), Value::String(name.into()));
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{}", Value::Object(obj));
    let _ = out.flush();
}

pub fn progress(stage: &str, pct: f64) {
    if json_mode() {
        event("progress", json!({ "stage": stage, "percent": (pct * 10.0).round() / 10.0 }));
    } else if !QUIET.load(Ordering::Relaxed) {
        eprint!("\r  {stage:<10} {pct:5.1}%   ");
        if pct >= 100.0 {
            eprintln!();
        }
        let _ = std::io::stderr().flush();
    }
}

/// Final result of a command. In json mode: {"ok":true,"data":...}
pub fn finish(data: Value, human: impl FnOnce(&Value)) {
    if json_mode() {
        println!("{}", json!({ "ok": true, "data": data }));
    } else {
        human(&data);
    }
}

/// Read one line from stdin on a blocking thread (stdin is shared, buffered).
pub async fn read_line() -> Result<String> {
    tokio::task::spawn_blocking(|| {
        let mut s = String::new();
        let n = std::io::stdin().lock().read_line(&mut s)?;
        if n == 0 {
            return Err(anyhow!("stdin closed"));
        }
        Ok(s.trim_end_matches(['\r', '\n']).to_string())
    })
    .await?
}

pub fn read_line_blocking() -> Result<String> {
    let mut s = String::new();
    let n = std::io::stdin().lock().read_line(&mut s)?;
    if n == 0 {
        return Err(anyhow!("stdin closed"));
    }
    Ok(s.trim_end_matches(['\r', '\n']).to_string())
}

pub fn prompt(q: &str) -> Result<String> {
    eprint!("{q}");
    std::io::stderr().flush()?;
    read_line_blocking()
}

pub fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Days since 1970-01-01 for a civil date (Howard Hinnant's algorithm).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

/// Parse "2026-12-05T10:11:12Z" (what plist dates and Apple JSON look like).
pub fn parse_iso(s: &str) -> Option<i64> {
    let s = s.trim();
    let (date, time) = s.split_once('T').unwrap_or((s, "00:00:00Z"));
    let mut dp = date.split('-').map(|x| x.parse::<i64>().ok());
    let (y, mo, d) = (dp.next()??, dp.next()??, dp.next()??);
    let time = time.trim_end_matches('Z');
    let time = time.split(['+', '.']).next().unwrap_or("0:0:0");
    let mut tp = time.split(':').map(|x| x.parse::<i64>().unwrap_or(0));
    let (h, mi, se) = (tp.next().unwrap_or(0), tp.next().unwrap_or(0), tp.next().unwrap_or(0));
    Some(days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60 + se)
}

pub fn fmt_ts(ts: i64) -> String {
    let days = ts.div_euclid(86400);
    let secs = ts.rem_euclid(86400);
    // civil_from_days
    let z = days + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!("{y:04}-{m:02}-{d:02} {:02}:{:02} UTC", secs / 3600, (secs % 3600) / 60)
}

pub fn plist_date(d: &plist::Date) -> i64 {
    let st: std::time::SystemTime = (*d).into();
    st.duration_since(std::time::UNIX_EPOCH)
        .map(|x| x.as_secs() as i64)
        .unwrap_or(0)
}

/// "in 3d 4h" / "2h ago"
pub fn rel(ts: i64) -> String {
    let diff = ts - now();
    let a = diff.abs();
    let txt = if a >= 86400 {
        format!("{}d {}h", a / 86400, (a % 86400) / 3600)
    } else if a >= 3600 {
        format!("{}h {}m", a / 3600, (a % 3600) / 60)
    } else {
        format!("{}m", a / 60)
    };
    if diff >= 0 { format!("in {txt}") } else { format!("{txt} ago") }
}

static MACHINE: OnceLock<String> = OnceLock::new();
pub fn set_machine_name(name: String) {
    let _ = MACHINE.set(name);
}
pub fn machine_name() -> String {
    MACHINE.get().cloned().unwrap_or_else(|| "ipasl".into())
}

/// Print a simple aligned table to stdout.
pub fn table(headers: &[&str], rows: &[Vec<String>]) {
    let mut w: Vec<usize> = headers.iter().map(|h| h.chars().count()).collect();
    for r in rows {
        for (i, c) in r.iter().enumerate() {
            if i < w.len() {
                w[i] = w[i].max(c.chars().count());
            }
        }
    }
    let line = |cells: Vec<String>| {
        let mut s = String::new();
        for (i, c) in cells.iter().enumerate() {
            let pad = w[i].saturating_sub(c.chars().count());
            s.push_str(c);
            if i + 1 < cells.len() {
                s.push_str(&" ".repeat(pad + 2));
            }
        }
        println!("{}", s.trim_end());
    };
    line(headers.iter().map(|s| s.to_string()).collect());
    line(w.iter().map(|n| "-".repeat(*n)).collect());
    for r in rows {
        line(r.clone());
    }
}
