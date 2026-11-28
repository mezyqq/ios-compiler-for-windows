//! ipasl: sideload iOS apps with a free Apple ID from Windows, Linux and FreeBSD.

mod anisette;
mod auth;
mod deb;
mod device;
mod flow;
mod ipa;
mod macho;
mod patch;
mod store;
mod tools;
mod util;

use std::path::PathBuf;
use std::sync::Arc;

use anyhow::{Context, Result, bail};
use clap::{Args, CommandFactory, Parser, Subcommand};
use isideload::dev::app_ids::AppIdsApi;
use isideload::dev::certificates::CertificatesApi;
use isideload::dev::developer_session::{DeveloperSession, TeamsApi};
use serde_json::{Value, json};

use crate::flow::InstallOpts;
use crate::store::{AppsDb, Config, Secrets};
use crate::util::{RcExt, finish, say, table};

#[derive(Args, Clone, Default, Debug)]
pub struct Global {
    /// Machine-readable output: JSON lines on stdout (events, then {"ok":..,"data":..})
    #[arg(long, global = true)]
    pub json: bool,
    /// Apple ID to use (full address or a unique prefix of a saved one)
    #[arg(short = 'a', long, global = true)]
    pub account: Option<String>,
    /// Anisette server URL, or "auto" for the fastest known one
    #[arg(long, global = true)]
    pub anisette: Option<String>,
    /// Device UDID (or a prefix, or the device name)
    #[arg(short = 'u', long, global = true)]
    pub udid: Option<String>,
    /// Developer team id, when the Apple ID is in several teams
    #[arg(long, global = true)]
    pub team: Option<String>,
    /// Read the Apple ID password from the first line of stdin
    #[arg(long, global = true)]
    pub password_stdin: bool,
    /// Don't remember the password after a successful login
    #[arg(long, global = true)]
    pub no_save_password: bool,
    /// More logging (-v info, -vv debug)
    #[arg(short = 'v', long, action = clap::ArgAction::Count, global = true)]
    pub verbose: u8,
    /// Also write the log to this file
    #[arg(long, global = true)]
    pub log_file: Option<PathBuf>,
    /// Name this computer shows on the certificate (default "ipasl" or the saved one)
    #[arg(long, global = true)]
    pub machine_name: Option<String>,
    /// Only print results, no progress
    #[arg(short = 'q', long, global = true)]
    pub quiet: bool,
}

#[derive(Clone)]
pub struct Ctx {
    pub secrets: Arc<Secrets>,
    pub cfg: Config,
    pub g: Global,
}

#[derive(Parser)]
#[command(name = "ipasl", version, about = "Sideload iOS apps with a free Apple ID: sign, patch, install, refresh", long_about = None)]
struct Cli {
    #[command(flatten)]
    g: Global,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Apple IDs: add, list, remove, pick the default
    #[command(subcommand)]
    Account(AccountCmd),
    /// Anisette servers (needed for Apple login)
    #[command(subcommand)]
    Anisette(AnisetteCmd),
    /// List connected devices
    Devices,
    /// Things you can do with a connected device
    #[command(subcommand)]
    Device(DeviceCmd),
    /// Sign and install one or more IPAs (files or URLs)
    #[command(visible_alias = "i")]
    Install {
        /// .ipa files, unpacked .app folders or https:// links
        #[arg(required = true)]
        sources: Vec<String>,
        #[command(flatten)]
        o: InstallOpts,
    },
    /// Download and install SideStore (or LiveContainer+SideStore) with a pairing file
    Sidestore {
        #[arg(long)]
        nightly: bool,
        /// LiveContainer with SideStore built in
        #[arg(long)]
        livecontainer: bool,
        #[command(flatten)]
        o: InstallOpts,
    },
    /// Sign an IPA and save it instead of installing
    Sign {
        source: String,
        #[arg(short, long)]
        output: PathBuf,
        /// Also register this device and include it in the profile
        #[arg(long)]
        for_device: bool,
        #[command(flatten)]
        o: InstallOpts,
    },
    /// Rename, re-icon, clone or inject tweaks into an IPA without signing
    Patch {
        source: String,
        #[arg(short, long)]
        output: PathBuf,
        #[command(flatten)]
        o: InstallOpts,
    },
    /// Check an IPA before installing: iOS version, architectures, encryption, extensions
    #[command(visible_alias = "info")]
    Check {
        source: String,
        /// Compare against the connected device
        #[arg(long)]
        device: bool,
    },
    /// Apps installed by ipasl and when they expire
    Apps {
        /// Only apps expiring within N days; exit code 3 if there are any
        #[arg(long)]
        expiring: Option<f64>,
        /// Write the list to a .csv or .json file
        #[arg(long)]
        export: Option<PathBuf>,
        /// Stop tracking an app (bundle id or name)
        #[arg(long)]
        forget: Option<String>,
    },
    /// Re-sign tracked apps before they expire (free accounts: every 7 days)
    Refresh {
        /// Refresh apps expiring within this many days
        #[arg(long, default_value_t = 2.0)]
        within: f64,
        /// Refresh everything on connected devices
        #[arg(long)]
        all: bool,
        #[arg(long)]
        revoke_oldest: bool,
        /// Only these apps (bundle id part or name)
        apps: Vec<String>,
    },
    /// Run `ipasl refresh` automatically every day
    #[command(subcommand)]
    Schedule(ScheduleCmd),
    /// Development certificates of the account
    #[command(subcommand)]
    Certs(CertsCmd),
    /// App IDs (free accounts: 10 per 7 days)
    #[command(subcommand, name = "appids")]
    AppIds(AppIdsCmd),
    /// Developer teams of the account
    Teams {
        /// Remember this team for the account
        #[arg(long)]
        set: Option<String>,
    },
    /// Pairing files for SideStore, LiveContainer, StikDebug, Feather...
    #[command(subcommand)]
    Pairing(PairingCmd),
    /// Look for common setup problems
    Doctor,
    /// Print shell completions
    Completions { shell: clap_complete::Shell },
    /// Export / import settings and the app list (no passwords)
    #[command(subcommand)]
    Config(ConfigCmd),
}

#[derive(Subcommand)]
enum AccountCmd {
    /// Log in once (asks for password and 2FA) and remember the account
    Add { email: String },
    List,
    /// Forget the account and its saved password
    Remove { email: String },
    /// Use this account when --account isn't given
    Default { email: String },
    /// Try logging in with the saved password
    Check { email: Option<String> },
}

#[derive(Subcommand)]
enum AnisetteCmd {
    /// Known public servers with their response time
    List,
    Ping { url: String },
    /// Use this server from now on ("auto" = fastest each time)
    Set { url: String },
    /// Forget the anisette identity (fixes most "-36607" / login loop errors)
    Reset,
}

#[derive(Subcommand)]
enum DeviceCmd {
    /// iOS version, model, storage, battery, Developer Mode...
    Info,
    /// Installed apps
    Apps {
        /// Include Apple's apps
        #[arg(long)]
        all: bool,
        /// Only sideloaded ones
        #[arg(long)]
        sideloaded: bool,
    },
    Uninstall { bundle_id: String },
    /// Provisioning profiles on the device
    Profiles,
    RmProfile { uuid: String },
    /// Remove expired profiles
    CleanProfiles,
    /// Developer Mode: status | reveal | enable | accept
    Devmode {
        #[arg(default_value = "status")]
        action: String,
    },
    Screenshot { output: Option<PathBuf> },
    /// Live device log
    Syslog {
        /// Only lines containing this text
        #[arg(long)]
        grep: Option<String>,
        /// Only this process
        #[arg(long)]
        process: Option<String>,
        /// Stop after N lines
        #[arg(short = 'n', long)]
        lines: Option<usize>,
    },
    /// Crash logs: list | pull | clear
    Crashes {
        #[arg(default_value = "list")]
        action: String,
        /// Only reports whose name contains this (e.g. the app name)
        #[arg(long)]
        filter: Option<String>,
        #[arg(short, long, default_value = "crashes")]
        output: PathBuf,
    },
    /// Wi-Fi sync: on | off | status (lets tools reach the phone without a cable)
    Wifi {
        #[arg(default_value = "status")]
        state: String,
    },
    Restart,
    Shutdown,
    Sleep,
    Battery,
    /// Save an app's home screen icon as PNG
    Icon { bundle_id: String, output: Option<PathBuf> },
    Wallpaper {
        #[arg(long)]
        lock: bool,
        output: Option<PathBuf>,
    },
    /// Save the home screen layout
    LayoutBackup { output: PathBuf },
    LayoutRestore { file: PathBuf },
    /// Fake GPS location (needs Developer Mode / a mounted developer image); no coords = reset
    Location { lat: Option<f64>, lon: Option<f64> },
    /// List files (Media, or an app's Documents with --app)
    Ls {
        #[arg(default_value = "/")]
        path: String,
        #[arg(long)]
        app: Option<String>,
    },
    Pull {
        remote: String,
        local: PathBuf,
        #[arg(long)]
        app: Option<String>,
    },
    Push {
        local: PathBuf,
        remote: String,
        #[arg(long)]
        app: Option<String>,
    },
    Rm {
        remote: String,
        #[arg(long)]
        app: Option<String>,
    },
    /// Copy an app's Documents to a folder (save game saves before reinstalling)
    BackupDocs { bundle_id: String, dir: PathBuf },
    RestoreDocs { bundle_id: String, dir: PathBuf },
}

#[derive(Subcommand)]
enum ScheduleCmd {
    Install {
        #[arg(long, default_value = "10:00")]
        at: String,
    },
    Remove,
    Status,
}

#[derive(Subcommand)]
enum CertsCmd {
    List,
    Revoke { serial: String },
    /// Save the certificate and key as .p12 (for other signing tools)
    ExportP12 {
        output: PathBuf,
        /// Password for the .p12 (asked if not given)
        #[arg(long)]
        p12_password: Option<String>,
    },
}

#[derive(Subcommand)]
enum AppIdsCmd {
    List,
    Delete { id: String },
    /// Download the provisioning profile of an App ID
    Profile { id: String, output: PathBuf },
}

#[derive(Subcommand)]
enum PairingCmd {
    /// Save the pairing file for the connected device
    Export {
        output: PathBuf,
        /// auto | lockdown | rp
        #[arg(long, default_value = "auto")]
        kind: String,
    },
    /// Put the pairing file into an app (bundle id or name like SideStore)
    Place {
        app: Option<String>,
        /// auto | lockdown | rp
        #[arg(long, default_value = "auto")]
        kind: String,
    },
    /// Apps on the device that take a pairing file
    Apps,
    /// Forget the saved RemotePairing record and make a new one next time
    Reset,
}

#[derive(Subcommand)]
enum ConfigCmd {
    Export { output: PathBuf },
    Import { file: PathBuf },
    /// Where ipasl keeps its files
    Path,
}

// ------------------------------------------------------------------ main

fn init_logging(g: &Global) {
    use tracing_subscriber::EnvFilter;
    let lvl = match g.verbose {
        0 => "warn",
        1 => "info",
        _ => "debug",
    };
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new(lvl));
    let b = tracing_subscriber::fmt().with_env_filter(filter).with_target(false);
    if let Some(p) = &g.log_file
        && let Ok(f) = std::fs::OpenOptions::new().create(true).append(true).open(p)
    {
        b.with_ansi(false).with_writer(std::sync::Mutex::new(f)).init();
        return;
    }
    b.with_writer(std::io::stderr).init();
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();
    util::set_json(cli.g.json);
    util::set_quiet(cli.g.quiet);
    init_logging(&cli.g);
    let _ = rustls::crypto::ring::default_provider().install_default();
    let _ = isideload::init();

    let code = match run(cli).await {
        Ok(c) => c,
        Err(e) => {
            if util::json_mode() {
                println!("{}", json!({ "ok": false, "error": format!("{e:#}") }));
            } else {
                eprintln!("error: {e:#}");
            }
            1
        }
    };
    std::process::exit(code);
}

async fn run(cli: Cli) -> Result<i32> {
    let mut cfg = Config::load()?;
    let machine = cli.g.machine_name.clone().or(cfg.machine_name.clone()).unwrap_or_else(|| "ipasl".into());
    util::set_machine_name(machine);
    let secrets = Arc::new(Secrets::open()?);
    if let Cmd::Completions { shell } = &cli.cmd {
        clap_complete::generate(*shell, &mut Cli::command(), "ipasl", &mut std::io::stdout());
        return Ok(0);
    }
    let ctx = Ctx { secrets, cfg: cfg.clone(), g: cli.g.clone() };

    match cli.cmd {
        Cmd::Account(c) => account(&ctx, &mut cfg, c).await?,
        Cmd::Anisette(c) => anisette_cmd(&ctx, &mut cfg, c).await?,
        Cmd::Devices => {
            let d = device::list().await?;
            finish(json!(d), |_| {
                if d.is_empty() {
                    println!("No devices. Plug one in, unlock it and tap Trust.");
                }
                table(
                    &["UDID", "NAME", "iOS", "MODEL", "LINK"],
                    &d.iter().map(|d| vec![d.udid.clone(), d.name.clone(), d.version.clone(), d.model.clone(), d.connection.clone()]).collect::<Vec<_>>(),
                )
            });
        }
        Cmd::Device(c) => device_cmd(&ctx, c).await?,
        Cmd::Install { sources, o } => return install_many(&ctx, &sources, &o).await,
        Cmd::Sidestore { nightly, livecontainer, o } => {
            let url = match (livecontainer, nightly) {
                (false, false) => "https://github.com/SideStore/SideStore/releases/latest/download/SideStore.ipa",
                (false, true) => "https://github.com/SideStore/SideStore/releases/download/nightly/SideStore.ipa",
                (true, false) => "https://github.com/LiveContainer/LiveContainer/releases/latest/download/LiveContainer+SideStore.ipa",
                (true, true) => "https://github.com/LiveContainer/LiveContainer/releases/download/nightly/LiveContainer+SideStore.ipa",
            };
            let mut o = o;
            o.redownload = o.redownload || nightly;
            return install_many(&ctx, &[url.to_string()], &o).await;
        }
        Cmd::Sign { source, output, for_device, o } => {
            let dev = if for_device { Some(device::pick(&ctx).await?) } else { None };
            let v = flow::sign_to(&ctx, &source, &output, &o, dev.as_ref()).await?;
            finish(v, |v| println!("Signed: {}", v["output"].as_str().unwrap_or("")));
        }
        Cmd::Patch { source, output, o } => {
            let local = flow::fetch(&source, o.redownload).await?;
            let log = flow::patch_to(&local, &output, &o)?;
            finish(json!({ "output": output, "changes": log }), |_| {
                println!("Wrote {} ({} change(s))", output.display(), log.len())
            });
        }
        Cmd::Check { source, device: with_dev } => {
            let local = flow::fetch(&source, false).await?;
            let dev = if with_dev { Some(device::pick(&ctx).await?) } else { None };
            let w = ipa::Work::new("check")?;
            let app = ipa::unpack(&local, &w.dir)?;
            let (info, errors, warnings) = ipa::check(&app, dev.as_ref().map(|d| d.version.as_str()), dev.as_ref().map(|d| d.model.as_str()))?;
            let sha = if local.is_file() { ipa::sha256_file(&local).ok() } else { None };
            let ok = errors.is_empty();
            finish(json!({ "info": info, "errors": errors, "warnings": warnings, "sha256": sha }), |_| {
                if let Value::Object(m) = &info {
                    for (k, v) in m {
                        let s = match v {
                            Value::String(s) => s.clone(),
                            other => other.to_string(),
                        };
                        println!("{k:<22} {s}");
                    }
                }
                if let Some(s) = &sha {
                    println!("{:<22} {s}", "sha256");
                }
                for w in &warnings {
                    println!("note:    {w}");
                }
                for e in &errors {
                    println!("problem: {e}");
                }
                if ok {
                    println!("Looks fine.");
                }
            });
            return Ok(if ok { 0 } else { 2 });
        }
        Cmd::Apps { expiring, export, forget } => return apps_cmd(expiring, export, forget),
        Cmd::Refresh { within, all, revoke_oldest, apps } => {
            let v = flow::refresh(&ctx, within, all, &apps, revoke_oldest).await?;
            let failed = v["failed"].as_array().map(|a| a.len()).unwrap_or(0);
            let done = v["refreshed"].as_array().map(|a| a.len()).unwrap_or(0);
            finish(v.clone(), |v| {
                if done + failed > 0 {
                    println!("\nRefreshed {done}, failed {failed}");
                    for f in v["failed"].as_array().into_iter().flatten() {
                        println!("  {}: {}", f["bundle_id"].as_str().unwrap_or("?"), f["error"].as_str().unwrap_or(""));
                    }
                }
            });
            return Ok(if failed > 0 { 1 } else { 0 });
        }
        Cmd::Schedule(c) => schedule(c)?,
        Cmd::Certs(c) => certs(&ctx, c).await?,
        Cmd::AppIds(c) => appids(&ctx, c).await?,
        Cmd::Teams { set } => {
            let email = auth::resolve_email(&ctx)?;
            let mut acc = auth::login_account(&ctx, &email, true).await?;
            let mut dev = DeveloperSession::from_account(&mut acc).await.rc()?;
            let teams = dev.list_teams().await.rc()?;
            if let Some(want) = set {
                let t = teams
                    .iter()
                    .find(|t| t.team_id.eq_ignore_ascii_case(&want) || t.name.as_deref() == Some(want.as_str()))
                    .with_context(|| format!("no team '{want}'"))?;
                cfg.teams.insert(email.clone(), t.team_id.clone());
                cfg.save()?;
                say(format!("{email} will use team {}", t.team_id));
            }
            let v: Vec<Value> = teams.iter().map(auth::team_json).collect();
            let cur = cfg.teams.get(&email).cloned();
            finish(json!(v), |_| {
                table(
                    &["ID", "NAME", "TYPE", ""],
                    &teams
                        .iter()
                        .map(|t| {
                            vec![
                                t.team_id.clone(),
                                t.name.clone().unwrap_or_default(),
                                t.r#type.clone().unwrap_or_default(),
                                if cur.as_deref() == Some(t.team_id.as_str()) { "*".into() } else { String::new() },
                            ]
                        })
                        .collect::<Vec<_>>(),
                )
            });
        }
        Cmd::Pairing(c) => pairing(&ctx, c).await?,
        Cmd::Doctor => return doctor(&ctx).await,
        Cmd::Completions { .. } => unreachable!(),
        Cmd::Config(c) => config_cmd(&mut cfg, c)?,
    }
    Ok(0)
}

// ------------------------------------------------------------------ install

async fn install_many(ctx: &Ctx, sources: &[String], o: &InstallOpts) -> Result<i32> {
    let dev = device::pick(ctx).await?;
    say(format!("Device: {} (iOS {}, {})", dev.name, dev.version, dev.udid));
    let mut sess = flow::Session::default();
    let mut ok = vec![];
    let mut failed = vec![];
    for (i, src) in sources.iter().enumerate() {
        if sources.len() > 1 {
            say(format!("\n[{}/{}] {src}", i + 1, sources.len()));
        }
        match flow::install_one(ctx, &mut sess, &dev, src, o).await {
            Ok(v) => ok.push(v),
            Err(e) => {
                if sources.len() == 1 {
                    return Err(e);
                }
                say(format!("  failed: {e:#}"));
                failed.push(json!({ "source": src, "error": format!("{e:#}") }));
            }
        }
    }
    let nf = failed.len();
    finish(json!({ "installed": ok, "failed": failed }), |_| {
        if sources.len() > 1 {
            println!("\nInstalled {}, failed {nf}", ok.len());
        }
    });
    Ok(if nf > 0 { 1 } else { 0 })
}

fn apps_cmd(expiring: Option<f64>, export: Option<PathBuf>, forget: Option<String>) -> Result<i32> {
    let mut db = AppsDb::load()?;
    if let Some(f) = forget {
        let before = db.apps.len();
        db.apps.retain(|a| !(a.bundle_id == f || a.name.eq_ignore_ascii_case(&f) || a.original_bundle_id == f));
        db.save()?;
        say(format!("Forgot {} app(s)", before - db.apps.len()));
        return Ok(0);
    }
    let now = util::now();
    let mut apps: Vec<&store::TrackedApp> = db
        .apps
        .iter()
        .filter(|a| expiring.is_none_or(|d| a.expires_at <= now + (d * 86400.0) as i64))
        .collect();
    apps.sort_by_key(|a| a.expires_at);
    if let Some(p) = export {
        if p.extension().is_some_and(|e| e.eq_ignore_ascii_case("csv")) {
            let mut s = String::from("name,bundle_id,version,account,team,device,udid,installed,expires\n");
            for a in &apps {
                let q = |x: &str| format!("\"{}\"", x.replace('"', "\"\""));
                s.push_str(&format!(
                    "{},{},{},{},{},{},{},{},{}\n",
                    q(&a.name),
                    q(&a.bundle_id),
                    q(&a.version),
                    q(&a.account),
                    q(&a.team_id),
                    q(&a.device_name),
                    q(&a.udid),
                    util::fmt_ts(a.installed_at),
                    util::fmt_ts(a.expires_at)
                ));
            }
            std::fs::write(&p, s)?;
        } else {
            std::fs::write(&p, serde_json::to_string_pretty(&apps)?)?;
        }
        say(format!("Saved {} app(s) to {}", apps.len(), p.display()));
    }
    let v = json!(apps
        .iter()
        .map(|a| {
            let mut v = serde_json::to_value(a).unwrap_or_default();
            v["days_left"] = json!(((a.expires_at - now) as f64 / 86400.0 * 10.0).round() / 10.0);
            v
        })
        .collect::<Vec<_>>());
    let any = !apps.is_empty();
    finish(v, |_| {
        if apps.is_empty() {
            println!("{}", if expiring.is_some() { "Nothing expires that soon." } else { "No apps installed with ipasl yet." });
            return;
        }
        table(
            &["NAME", "VERSION", "DEVICE", "ACCOUNT", "EXPIRES"],
            &apps
                .iter()
                .map(|a| {
                    vec![
                        a.name.clone(),
                        a.version.clone(),
                        a.device_name.clone(),
                        a.account.clone(),
                        format!("{} ({})", util::fmt_ts(a.expires_at), util::rel(a.expires_at)),
                    ]
                })
                .collect::<Vec<_>>(),
        )
    });
    Ok(if expiring.is_some() && any { 3 } else { 0 })
}

// ------------------------------------------------------------------ accounts

async fn account(ctx: &Ctx, cfg: &mut Config, c: AccountCmd) -> Result<()> {
    match c {
        AccountCmd::Add { email } => {
            let email = email.trim().to_lowercase();
            if !email.contains('@') {
                bail!("'{email}' doesn't look like an Apple ID");
            }
            let mut acc = auth::login_account(ctx, &email, false).await?;
            let mut dev = DeveloperSession::from_account(&mut acc).await.rc()?;
            let teams = dev.list_teams().await.rc().unwrap_or_default();
            cfg.add_account(&email);
            cfg.save()?;
            let v: Vec<Value> = teams.iter().map(auth::team_json).collect();
            finish(json!({ "email": email, "teams": v }), |_| {
                println!("Added {email}. Teams: {}", teams.iter().map(|t| t.team_id.clone()).collect::<Vec<_>>().join(", "));
                if teams.is_empty() {
                    println!("No developer team yet: sign in once at https://developer.apple.com/account and accept the terms.");
                }
            });
        }
        AccountCmd::List => {
            let rows: Vec<Vec<String>> = cfg
                .accounts
                .iter()
                .map(|a| {
                    let saved = ctx.secrets.get(&Secrets::password_key(a)).ok().flatten().is_some();
                    vec![
                        a.clone(),
                        if cfg.default_account.as_deref() == Some(a.as_str()) { "default".into() } else { String::new() },
                        if saved { "saved".into() } else { "ask".into() },
                        cfg.teams.get(a).cloned().unwrap_or_default(),
                    ]
                })
                .collect();
            let v: Vec<Value> = rows
                .iter()
                .map(|r| json!({ "email": r[0], "default": !r[1].is_empty(), "password_saved": r[2] == "saved", "team": r[3] }))
                .collect();
            finish(json!(v), |_| {
                if rows.is_empty() {
                    println!("No accounts. Add one: ipasl account add you@example.com");
                } else {
                    table(&["APPLE ID", "", "PASSWORD", "TEAM"], &rows)
                }
            });
        }
        AccountCmd::Remove { email } => {
            let e = email.to_lowercase();
            cfg.accounts.retain(|a| *a != e);
            if cfg.default_account.as_deref() == Some(e.as_str()) {
                cfg.default_account = cfg.accounts.first().cloned();
            }
            cfg.teams.remove(&e);
            cfg.save()?;
            ctx.secrets.remove(&Secrets::password_key(&e))?;
            // isideload keeps tokens/certs under keys containing the email
            let n = ctx.secrets.remove_prefix(&format!("{e}"))?;
            say(format!("Removed {e} ({n} saved item(s) cleared)"));
        }
        AccountCmd::Default { email } => {
            let mut c2 = ctx.clone();
            c2.g.account = Some(email);
            let e = auth::resolve_email(&c2)?;
            if !cfg.accounts.contains(&e) {
                bail!("{e} isn't saved; add it first");
            }
            cfg.default_account = Some(e.clone());
            cfg.save()?;
            say(format!("Default account: {e}"));
        }
        AccountCmd::Check { email } => {
            let mut c2 = ctx.clone();
            if email.is_some() {
                c2.g.account = email;
            }
            let e = auth::resolve_email(&c2)?;
            let mut acc = auth::login_account(&c2, &e, true).await?;
            let mut dev = DeveloperSession::from_account(&mut acc).await.rc()?;
            let teams = dev.list_teams().await.rc()?;
            finish(json!({ "email": e, "ok": true, "teams": teams.len() }), |_| println!("{e}: login works ({} team(s))", teams.len()));
        }
    }
    Ok(())
}

async fn anisette_cmd(ctx: &Ctx, cfg: &mut Config, c: AnisetteCmd) -> Result<()> {
    match c {
        AnisetteCmd::List => {
            let futs = anisette::KNOWN.iter().map(|(u, d)| async move { (u.to_string(), d.to_string(), anisette::ping(u).await) });
            let res = futures::future::join_all(futs).await;
            let cur = cfg.anisette.clone().unwrap_or_else(|| anisette::DEFAULT.into());
            let v: Vec<Value> = res
                .iter()
                .map(|(u, d, r)| json!({ "url": u, "about": d, "ms": r.as_ref().ok(), "error": r.as_ref().err(), "current": *u == cur }))
                .collect();
            finish(json!(v), |_| {
                table(
                    &["URL", "PING", "", "ABOUT"],
                    &res.iter()
                        .map(|(u, d, r)| {
                            vec![
                                u.clone(),
                                match r {
                                    Ok(ms) => format!("{ms} ms"),
                                    Err(e) => format!("down ({e})"),
                                },
                                if *u == cur { "*".into() } else { String::new() },
                                d.clone(),
                            ]
                        })
                        .collect::<Vec<_>>(),
                );
                if cur == "auto" {
                    println!("(current: auto, fastest server each time)");
                }
            });
        }
        AnisetteCmd::Ping { url } => {
            let u = anisette::normalize(&url);
            match anisette::ping(&u).await {
                Ok(ms) => finish(json!({ "url": u, "ms": ms }), |_| println!("{u}: {ms} ms")),
                Err(e) => bail!("{u} doesn't answer: {e}"),
            }
        }
        AnisetteCmd::Set { url } => {
            let u = if url == "auto" { "auto".to_string() } else { anisette::normalize(&url) };
            if u != "auto"
                && let Err(e) = anisette::ping(&u).await
            {
                say(format!("warning: {u} doesn't answer right now ({e}); saved anyway"));
            }
            cfg.anisette = Some(u.clone());
            cfg.save()?;
            // a new server means a new identity
            ctx.secrets.remove(isideload::anisette::remote_v3::ANISETTE_STATE_KEY)?;
            say(format!("Anisette server: {u}"));
        }
        AnisetteCmd::Reset => {
            let removed = ctx.secrets.remove(isideload::anisette::remote_v3::ANISETTE_STATE_KEY)?;
            say(if removed { "Anisette identity cleared; the next login provisions a new one." } else { "Nothing to reset." });
        }
    }
    Ok(())
}

// ------------------------------------------------------------------ device

fn print_value(v: &Value) {
    match v {
        Value::Object(m) => {
            for (k, v) in m {
                let s = match v {
                    Value::String(s) => s.clone(),
                    Value::Null => "-".into(),
                    other => other.to_string(),
                };
                println!("{k:<28} {s}");
            }
        }
        other => println!("{other}"),
    }
}

async fn device_cmd(ctx: &Ctx, c: DeviceCmd) -> Result<()> {
    let dev = device::pick(ctx).await?;
    let u = dev.udid.as_str();
    match c {
        DeviceCmd::Info => {
            let mut v = device::info(u).await?;
            if let Ok(b) = tools::battery(u).await {
                v["Battery"] = b;
            }
            finish(v, print_value);
        }
        DeviceCmd::Apps { all, sideloaded } => {
            let mut a = device::apps(u, all).await?;
            if sideloaded {
                a.retain(|x| x.sideloaded);
            }
            finish(json!(a), |_| {
                table(
                    &["NAME", "BUNDLE ID", "VERSION", "SIDELOADED"],
                    &a.iter()
                        .map(|x| vec![x.name.clone(), x.bundle_id.clone(), x.version.clone(), if x.sideloaded { "yes".into() } else { String::new() }])
                        .collect::<Vec<_>>(),
                )
            });
        }
        DeviceCmd::Uninstall { bundle_id } => {
            let id = resolve_bundle(u, &bundle_id).await?;
            device::uninstall(u, &id).await?;
            let mut db = AppsDb::load()?;
            db.apps.retain(|a| !(a.bundle_id == id && a.udid == u));
            db.save()?;
            say(format!("Removed {id}"));
        }
        DeviceCmd::Profiles => {
            let p = device::profiles(u).await?;
            let now = util::now();
            finish(json!(p), |_| {
                table(
                    &["UUID", "NAME", "APP ID", "EXPIRES"],
                    &p.iter()
                        .map(|x| {
                            vec![
                                x.uuid.clone(),
                                x.name.clone(),
                                x.app_id.clone(),
                                format!("{}{}", util::rel(x.expires), if x.expires < now { " (expired)" } else { "" }),
                            ]
                        })
                        .collect::<Vec<_>>(),
                )
            });
        }
        DeviceCmd::RmProfile { uuid } => {
            device::remove_profile(u, &uuid).await?;
            say(format!("Removed profile {uuid}"));
        }
        DeviceCmd::CleanProfiles => {
            let now = util::now();
            let mut n = 0;
            for p in device::profiles(u).await? {
                if p.expires < now {
                    device::remove_profile(u, &p.uuid).await?;
                    n += 1;
                }
            }
            finish(json!({ "removed": n }), |_| println!("Removed {n} expired profile(s)"));
        }
        DeviceCmd::Devmode { action } => {
            let v = tools::devmode(u, &action).await?;
            finish(v, |v| {
                println!("Developer Mode: {}", if v["developer_mode"].as_bool() == Some(true) { "on" } else { "off" });
                if action == "reveal" {
                    println!("Now open Settings > Privacy & Security > Developer Mode on the phone.");
                }
            });
        }
        DeviceCmd::Screenshot { output } => {
            let p = tools::screenshot(u, output).await?;
            finish(json!({ "file": p }), |_| println!("Saved {}", p.display()));
        }
        DeviceCmd::Syslog { grep, process, lines } => tools::syslog(u, grep, process, lines).await?,
        DeviceCmd::Crashes { action, filter, output } => match action.as_str() {
            "list" => {
                let l = tools::crashes_list(u, filter.as_deref()).await?;
                finish(json!(l), |_| {
                    for x in &l {
                        println!("{x}");
                    }
                    if l.is_empty() {
                        println!("No crash reports.");
                    }
                });
            }
            "pull" => {
                let l = tools::crashes_pull(u, filter.as_deref(), &output).await?;
                finish(json!(l), |_| println!("Saved {} report(s) to {}", l.len(), output.display()));
            }
            "clear" => {
                let n = tools::crashes_clear(u, filter.as_deref()).await?;
                say(format!("Deleted {n} report(s)"));
            }
            o => bail!("unknown action '{o}' (list, pull, clear)"),
        },
        DeviceCmd::Wifi { state } => {
            let set = match state.as_str() {
                "on" => Some(true),
                "off" => Some(false),
                "status" => None,
                o => bail!("unknown state '{o}' (on, off, status)"),
            };
            let on = device::wifi(u, set).await?;
            finish(json!({ "wifi_sync": on }), |_| println!("Wi-Fi sync: {}", if on { "on" } else { "off" }));
        }
        DeviceCmd::Restart => tools::power(u, "restart").await?,
        DeviceCmd::Shutdown => tools::power(u, "shutdown").await?,
        DeviceCmd::Sleep => tools::power(u, "sleep").await?,
        DeviceCmd::Battery => {
            let v = tools::battery(u).await?;
            finish(v, print_value);
        }
        DeviceCmd::Icon { bundle_id, output } => {
            let id = resolve_bundle(u, &bundle_id).await?;
            let p = tools::icon(u, &id, output).await?;
            finish(json!({ "file": p }), |_| println!("Saved {}", p.display()));
        }
        DeviceCmd::Wallpaper { lock, output } => {
            let p = tools::wallpaper(u, lock, output).await?;
            finish(json!({ "file": p }), |_| println!("Saved {}", p.display()));
        }
        DeviceCmd::LayoutBackup { output } => {
            tools::layout_backup(u, &output).await?;
            say(format!("Saved the home screen layout to {}", output.display()));
        }
        DeviceCmd::LayoutRestore { file } => {
            tools::layout_restore(u, &file).await?;
            say("Home screen layout restored");
        }
        DeviceCmd::Location { lat, lon } => {
            let c = match (lat, lon) {
                (Some(a), Some(b)) => Some((a, b)),
                (None, None) => None,
                _ => bail!("give both latitude and longitude, or neither to reset"),
            };
            tools::location(u, c).await?;
            say(if c.is_some() { "Location set" } else { "Location back to real GPS" });
        }
        DeviceCmd::Ls { path, app } => {
            let app = match app {
                Some(a) => Some(resolve_bundle(u, &a).await?),
                None => None,
            };
            let l = tools::ls_media(u, &path, app.as_deref()).await?;
            finish(json!(l), |_| {
                for e in &l {
                    let kind = if e["dir"].as_bool() == Some(true) { "d" } else { "-" };
                    println!("{kind} {:>12}  {}", e["size"].as_u64().unwrap_or(0), e["name"].as_str().unwrap_or(""));
                }
            });
        }
        DeviceCmd::Pull { remote, local, app } => {
            let app = match app {
                Some(a) => Some(resolve_bundle(u, &a).await?),
                None => None,
            };
            let n = tools::pull(u, app.as_deref(), &remote, &local).await?;
            finish(json!({ "files": n }), |_| println!("Copied {n} file(s)"));
        }
        DeviceCmd::Push { local, remote, app } => {
            let app = match app {
                Some(a) => Some(resolve_bundle(u, &a).await?),
                None => None,
            };
            let n = tools::push(u, app.as_deref(), &local, &remote).await?;
            finish(json!({ "files": n }), |_| println!("Copied {n} file(s)"));
        }
        DeviceCmd::Rm { remote, app } => {
            let app = match app {
                Some(a) => Some(resolve_bundle(u, &a).await?),
                None => None,
            };
            tools::rm(u, app.as_deref(), &remote).await?;
            say(format!("Deleted {remote}"));
        }
        DeviceCmd::BackupDocs { bundle_id, dir } => {
            let id = resolve_bundle(u, &bundle_id).await?;
            let n = tools::backup_docs(u, &id, &dir).await?;
            finish(json!({ "files": n }), |_| println!("Saved {n} file(s) to {}", dir.display()));
        }
        DeviceCmd::RestoreDocs { bundle_id, dir } => {
            let id = resolve_bundle(u, &bundle_id).await?;
            let n = tools::restore_docs(u, &id, &dir).await?;
            finish(json!({ "files": n }), |_| println!("Restored {n} file(s)"));
        }
    }
    Ok(())
}

/// Accept a bundle id or an app name ("SideStore") and return the bundle id.
async fn resolve_bundle(udid: &str, want: &str) -> Result<String> {
    let apps = device::apps(udid, false).await?;
    if apps.iter().any(|a| a.bundle_id == want) {
        return Ok(want.to_string());
    }
    let w = want.to_lowercase();
    let m: Vec<_> = apps.iter().filter(|a| a.name.to_lowercase() == w || a.bundle_id.to_lowercase().starts_with(&w)).collect();
    match m.len() {
        1 => Ok(m[0].bundle_id.clone()),
        0 => {
            if want.contains('.') {
                Ok(want.to_string())
            } else {
                bail!("no app called '{want}' on the device")
            }
        }
        _ => bail!(
            "'{want}' matches several apps: {}",
            m.iter().map(|a| a.bundle_id.as_str()).collect::<Vec<_>>().join(", ")
        ),
    }
}

// ------------------------------------------------------------------ certs / app ids

async fn dev_session(ctx: &Ctx) -> Result<(String, DeveloperSession, isideload::dev::teams::DeveloperTeam)> {
    let email = auth::resolve_email(ctx)?;
    let mut acc = auth::login_account(ctx, &email, true).await?;
    let mut dev = DeveloperSession::from_account(&mut acc).await.rc()?;
    let teams = dev.list_teams().await.rc()?;
    let want = ctx.g.team.clone().or_else(|| ctx.cfg.teams.get(&email).cloned());
    let team = match want {
        Some(w) => teams.iter().find(|t| t.team_id.eq_ignore_ascii_case(&w)).cloned(),
        None => teams.first().cloned(),
    }
    .context("no developer team on this account")?;
    Ok((email, dev, team))
}

async fn certs(ctx: &Ctx, c: CertsCmd) -> Result<()> {
    match c {
        CertsCmd::List => {
            let (_, mut dev, team) = dev_session(ctx).await?;
            let l = dev.list_all_development_certs(&team, None).await.rc()?;
            let v: Vec<Value> = l.iter().map(auth::cert_json).collect();
            finish(json!(v), |_| {
                table(
                    &["SERIAL", "NAME", "MACHINE", "EXPIRES"],
                    &l.iter()
                        .map(|c| {
                            vec![
                                c.serial_number.clone().unwrap_or_default(),
                                c.name.clone().unwrap_or_default(),
                                c.machine_name.clone().unwrap_or_default(),
                                c.expiration_date.as_ref().map(|d| util::fmt_ts(util::plist_date(d))).unwrap_or_default(),
                            ]
                        })
                        .collect::<Vec<_>>(),
                );
                if l.len() >= 2 {
                    println!("Both certificate slots are used; the next new computer will have to revoke one.");
                }
            });
        }
        CertsCmd::Revoke { serial } => {
            let (_, mut dev, team) = dev_session(ctx).await?;
            dev.revoke_development_cert(&team, &serial, None).await.rc()?;
            say(format!("Revoked {serial}. Apps signed with it stop opening until refreshed."));
        }
        CertsCmd::ExportP12 { output, p12_password } => {
            let (email, mut dev, team) = dev_session(ctx).await?;
            let pw = match p12_password {
                Some(p) => p,
                None if util::json_mode() => String::new(),
                None => rpassword::prompt_password("Password for the .p12 (empty = none): ")?,
            };
            let storage = store::SharedSecrets(ctx.secrets.clone());
            let id = isideload::sideload::cert_identity::CertificateIdentity::retrieve(
                &util::machine_name(),
                &email,
                &mut dev,
                &team,
                &storage,
                &auth::max_certs_behavior(false),
            )
            .await
            .rc()?;
            let p12 = id.as_p12(&pw).await.rc()?;
            std::fs::write(&output, p12)?;
            finish(json!({ "file": output }), |_| println!("Saved {}", output.display()));
        }
    }
    Ok(())
}

async fn appids(ctx: &Ctx, c: AppIdsCmd) -> Result<()> {
    let (_, mut dev, team) = dev_session(ctx).await?;
    match c {
        AppIdsCmd::List => {
            let r = dev.list_app_ids(&team, None).await.rc()?;
            let v: Vec<Value> = r
                .app_ids
                .iter()
                .map(|a| json!({ "id": a.app_id_id, "identifier": a.identifier, "name": a.name, "expires": a.expiration_date.as_ref().map(util::plist_date) }))
                .collect();
            let max = r.max_quantity;
            let avail = r.available_quantity;
            finish(json!({ "app_ids": v, "max": max, "available": avail }), |_| {
                table(
                    &["ID", "IDENTIFIER", "NAME", "EXPIRES"],
                    &r.app_ids
                        .iter()
                        .map(|a| {
                            vec![
                                a.app_id_id.clone(),
                                a.identifier.clone(),
                                a.name.clone(),
                                a.expiration_date.as_ref().map(|d| util::rel(util::plist_date(d))).unwrap_or_default(),
                            ]
                        })
                        .collect::<Vec<_>>(),
                );
                if let (Some(m), Some(a)) = (max, avail) {
                    println!("{a} of {m} new App IDs left this week.");
                }
            });
        }
        AppIdsCmd::Delete { id } => {
            let r = dev.list_app_ids(&team, None).await.rc()?;
            let a = r
                .app_ids
                .iter()
                .find(|a| a.app_id_id == id || a.identifier == id)
                .with_context(|| format!("no App ID '{id}'"))?;
            dev.delete_app_id(&team, &a.app_id_id, None).await.rc()?;
            say(format!(
                "Deleted {}. Note: free accounts get the slot back only after the 7-day window, deleting doesn't refund it.",
                a.identifier
            ));
        }
        AppIdsCmd::Profile { id, output } => {
            let r = dev.list_app_ids(&team, None).await.rc()?;
            let a = r
                .app_ids
                .iter()
                .find(|a| a.app_id_id == id || a.identifier == id)
                .with_context(|| format!("no App ID '{id}'"))?;
            let p = dev.download_team_provisioning_profile(&team, a, None).await.rc()?;
            std::fs::write(&output, p.encoded_profile.as_ref())?;
            finish(json!({ "file": output }), |_| println!("Saved {}", output.display()));
        }
    }
    Ok(())
}

// ------------------------------------------------------------------ pairing

async fn pairing(ctx: &Ctx, c: PairingCmd) -> Result<()> {
    let dev = device::pick(ctx).await?;
    match c {
        PairingCmd::Export { output, kind } => {
            let p = device::pairing_file_kind(ctx, &dev, &check_kind(&kind)?).await?;
            std::fs::write(&output, p)?;
            finish(json!({ "file": output }), |_| println!("Saved {}", output.display()));
        }
        PairingCmd::Apps => {
            let a = device::pairing_apps(&dev.udid).await?;
            finish(json!(a), |_| {
                if a.is_empty() {
                    println!("No app that takes a pairing file is installed.");
                }
                table(
                    &["APP", "BUNDLE ID", "FILE"],
                    &a.iter().map(|x| vec![x.name.clone(), x.bundle_id.clone(), x.path.clone()]).collect::<Vec<_>>(),
                )
            });
        }
        PairingCmd::Place { app, kind } => {
            let apps = device::pairing_apps(&dev.udid).await?;
            let chosen: Vec<&device::PairingApp> = match &app {
                Some(w) => {
                    let w = w.to_lowercase();
                    apps.iter().filter(|a| a.bundle_id.to_lowercase() == w || a.name.to_lowercase().starts_with(&w)).collect()
                }
                None => apps.iter().collect(),
            };
            if chosen.is_empty() {
                bail!("no matching app on the device (see: ipasl pairing apps)");
            }
            let p = device::pairing_file_kind(ctx, &dev, &check_kind(&kind)?).await?;
            for a in &chosen {
                device::place_file(&dev.udid, &a.bundle_id, &a.path, &p).await?;
                say(format!("Pairing file placed in {}", a.name));
            }
        }
        PairingCmd::Reset => {
            device::reset_pairing(ctx, &dev.udid)?;
            say("Saved pairing record forgotten. The next pairing asks Trust on the phone again.");
        }
    }
    Ok(())
}

fn check_kind(k: &str) -> Result<String> {
    match k {
        "auto" | "lockdown" | "rp" => Ok(k.to_string()),
        _ => bail!("--kind must be auto, lockdown or rp"),
    }
}

// ------------------------------------------------------------------ schedule

fn self_exe() -> Result<String> {
    Ok(std::env::current_exe()?.to_string_lossy().into_owned())
}

fn run_cmd(prog: &str, args: &[&str]) -> Result<String> {
    let o = std::process::Command::new(prog).args(args).output().with_context(|| format!("can't run {prog}"))?;
    let out = String::from_utf8_lossy(&o.stdout).to_string() + &String::from_utf8_lossy(&o.stderr);
    if !o.status.success() {
        bail!("{prog} failed: {}", out.trim());
    }
    Ok(out)
}

fn schedule(c: ScheduleCmd) -> Result<()> {
    let exe = self_exe()?;
    if cfg!(windows) {
        match c {
            ScheduleCmd::Install { at } => {
                let tr = format!("\"{exe}\" refresh --within 2 -q --log-file \"{}\"", store::home().join("refresh.log").display());
                run_cmd("schtasks", &["/Create", "/F", "/SC", "DAILY", "/ST", &at, "/TN", "ipasl refresh", "/TR", &tr])?;
                say(format!("Windows will run `ipasl refresh` daily at {at} (log: {}).", store::home().join("refresh.log").display()));
                say("The phone must be plugged in or on the same Wi-Fi with Wi-Fi sync on.");
            }
            ScheduleCmd::Remove => {
                run_cmd("schtasks", &["/Delete", "/F", "/TN", "ipasl refresh"])?;
                say("Removed the daily refresh");
            }
            ScheduleCmd::Status => {
                let o = run_cmd("schtasks", &["/Query", "/TN", "ipasl refresh", "/V", "/FO", "LIST"]).unwrap_or_else(|_| "not scheduled".into());
                println!("{}", o.trim());
            }
        }
        return Ok(());
    }
    if cfg!(target_os = "linux") {
        let dir = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
            .context("no HOME")?
            .join("systemd/user");
        match c {
            ScheduleCmd::Install { at } => {
                std::fs::create_dir_all(&dir)?;
                std::fs::write(
                    dir.join("ipasl-refresh.service"),
                    format!("[Unit]\nDescription=Re-sign sideloaded iOS apps\n\n[Service]\nType=oneshot\nExecStart=\"{exe}\" refresh --within 2 -q\n"),
                )?;
                std::fs::write(
                    dir.join("ipasl-refresh.timer"),
                    format!("[Unit]\nDescription=Daily ipasl refresh\n\n[Timer]\nOnCalendar=*-*-* {at}:00\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n"),
                )?;
                run_cmd("systemctl", &["--user", "daemon-reload"])?;
                run_cmd("systemctl", &["--user", "enable", "--now", "ipasl-refresh.timer"])?;
                say(format!("systemd timer installed: daily at {at}. Logs: journalctl --user -u ipasl-refresh"));
            }
            ScheduleCmd::Remove => {
                let _ = run_cmd("systemctl", &["--user", "disable", "--now", "ipasl-refresh.timer"]);
                let _ = std::fs::remove_file(dir.join("ipasl-refresh.timer"));
                let _ = std::fs::remove_file(dir.join("ipasl-refresh.service"));
                say("Removed the timer");
            }
            ScheduleCmd::Status => {
                println!("{}", run_cmd("systemctl", &["--user", "list-timers", "ipasl-refresh.timer"]).unwrap_or_else(|e| e.to_string()));
            }
        }
        return Ok(());
    }
    // FreeBSD, macOS, others: cron
    match c {
        ScheduleCmd::Install { at } => {
            let (h, m) = at.split_once(':').unwrap_or(("10", "00"));
            println!("Add this line with `crontab -e`:\n{m} {h} * * * \"{exe}\" refresh --within 2 -q");
        }
        ScheduleCmd::Remove => println!("Remove the ipasl line with `crontab -e`."),
        ScheduleCmd::Status => println!("{}", run_cmd("crontab", &["-l"]).unwrap_or_default()),
    }
    Ok(())
}

// ------------------------------------------------------------------ doctor / config

async fn doctor(ctx: &Ctx) -> Result<i32> {
    let mut checks: Vec<(String, bool, String)> = vec![];
    let mut add = |n: &str, ok: bool, d: String| checks.push((n.to_string(), ok, d));

    add("data folder", store::ensure_home().is_ok(), store::home().display().to_string());
    add(
        "accounts",
        !ctx.cfg.accounts.is_empty(),
        if ctx.cfg.accounts.is_empty() { "none; run: ipasl account add you@example.com".into() } else { ctx.cfg.accounts.join(", ") },
    );
    let url = auth::anisette_url(ctx).await.unwrap_or_else(|_| anisette::DEFAULT.into());
    match anisette::ping(&url).await {
        Ok(ms) => add("anisette", true, format!("{url} answers in {ms} ms")),
        Err(e) => add("anisette", false, format!("{url}: {e}. Try: ipasl anisette list")),
    }
    match device::list().await {
        Ok(d) if d.is_empty() => add("devices", false, "service OK but nothing connected / trusted".into()),
        Ok(d) => {
            add("devices", true, d.iter().map(|x| format!("{} (iOS {})", x.name, x.version)).collect::<Vec<_>>().join(", "));
            for x in &d {
                if !device::version_below(&x.version, 16, 0)
                    && let Ok(v) = tools::devmode(&x.udid, "status").await
                {
                    let on = v["developer_mode"].as_bool() == Some(true);
                    add(
                        &format!("developer mode ({})", x.name),
                        on,
                        if on { "on".into() } else { "off: sideloaded apps won't open. ipasl device devmode reveal".into() },
                    );
                }
                if let Some(f) = tools::free_space(&x.udid).await {
                    add(&format!("free space ({})", x.name), f > 500 * 1024 * 1024, format!("{} MB", f / 1_048_576));
                }
            }
        }
        Err(e) => add("devices", false, format!("{e:#}")),
    }
    let db = AppsDb::load().unwrap_or_default();
    let now = util::now();
    let expired = db.apps.iter().filter(|a| a.expires_at < now).count();
    let soon = db.apps.iter().filter(|a| a.expires_at >= now && a.expires_at < now + 2 * 86400).count();
    add(
        "tracked apps",
        expired == 0,
        format!("{} tracked, {soon} expire within 2 days, {expired} expired{}", db.apps.len(), if expired + soon > 0 { " (ipasl refresh)" } else { "" }),
    );

    let bad = checks.iter().filter(|c| !c.1).count();
    let v: Vec<Value> = checks.iter().map(|(n, ok, d)| json!({ "check": n, "ok": ok, "detail": d })).collect();
    finish(json!(v), |_| {
        for (n, ok, d) in &checks {
            println!("[{}] {n:<26} {d}", if *ok { " ok " } else { "FAIL" });
        }
    });
    Ok(if bad > 0 { 1 } else { 0 })
}

fn config_cmd(cfg: &mut Config, c: ConfigCmd) -> Result<()> {
    match c {
        ConfigCmd::Export { output } => {
            let db = AppsDb::load()?;
            let v = json!({ "config": cfg, "apps": db.apps });
            std::fs::write(&output, serde_json::to_string_pretty(&v)?)?;
            say(format!("Saved settings to {} (passwords are not included)", output.display()));
        }
        ConfigCmd::Import { file } => {
            let v: Value = serde_json::from_str(&std::fs::read_to_string(&file)?)?;
            if let Some(c) = v.get("config") {
                let n: Config = serde_json::from_value(c.clone())?;
                for a in &n.accounts {
                    cfg.add_account(a);
                }
                for (k, t) in n.teams {
                    cfg.teams.entry(k).or_insert(t);
                }
                if cfg.anisette.is_none() {
                    cfg.anisette = n.anisette;
                }
                cfg.save()?;
            }
            if let Some(a) = v.get("apps") {
                let apps: Vec<store::TrackedApp> = serde_json::from_value(a.clone())?;
                let mut db = AppsDb::load()?;
                for x in apps {
                    db.upsert(x);
                }
                db.save()?;
            }
            say("Imported. Passwords aren't part of the export; the first login asks again.");
        }
        ConfigCmd::Path => println!("{}", store::home().display()),
    }
    Ok(())
}
