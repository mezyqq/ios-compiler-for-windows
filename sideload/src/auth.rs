//! Apple ID login, 2FA, the "too many certificates" prompt, team choice.

use std::sync::Mutex;

use anyhow::{Context, Result, bail};
use futures::FutureExt;
use isideload::auth::apple_account::{AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse};
use isideload::dev::certificates::DevelopmentCertificate;
use isideload::dev::developer_session::{DeveloperSession, TeamsApi};
use isideload::dev::teams::DeveloperTeam;
use isideload::sideload::SideloaderBuilder;
use isideload::sideload::builder::{ExtensionsBehavior, ExtensionsBehaviorSelection, MaxCertsBehavior, TeamSelection};
use isideload::sideload::sideloader::Sideloader;
use isideload::util::callbacks::{ExtensionsBehaviorCallbackBox, MaxCertsCallbackBox};
use rootcause::prelude::*;
use serde_json::json;

use crate::Ctx;
use crate::store::{Secrets, SharedSecrets};
use crate::util::{self, RcExt, event, json_mode, say};

pub type Sl = Sideloader<MaxCertsCallbackBox, ExtensionsBehaviorCallbackBox>;

#[derive(Default, Clone, Copy)]
pub struct SlOpts {
    pub revoke_oldest: bool,
    pub register_all_extensions: bool,
}

static WANT_TEAM: Mutex<Option<String>> = Mutex::new(None);

fn pick_team(teams: &Vec<DeveloperTeam>) -> Option<String> {
    let want = WANT_TEAM.lock().ok().and_then(|g| g.clone());
    if let Some(want) = want {
        let w = want.to_uppercase();
        if let Some(t) = teams.iter().find(|t| t.team_id.to_uppercase() == w || t.name.as_deref() == Some(want.as_str())) {
            return Some(t.team_id.clone());
        }
    }
    teams.first().map(|t| t.team_id.clone())
}

// ------------------------------------------------------------------ password

fn get_password(ctx: &Ctx, email: &str, allow_stored: bool) -> Result<(String, bool)> {
    if ctx.g.password_stdin {
        let p = anyhow::Context::context(util::read_line_blocking(), "expected the password on the first line of stdin")?;
        return Ok((p, false));
    }
    if allow_stored && let Some(p) = ctx.secrets.get(&Secrets::password_key(email))? {
        return Ok((p, true));
    }
    if json_mode() {
        event("password_required", json!({ "email": email }));
        return Ok((util::read_line_blocking()?, false));
    }
    let p = rpassword::prompt_password(format!("Apple ID password for {email}: "))?;
    if p.is_empty() {
        bail!("empty password");
    }
    Ok((p, false))
}

// ------------------------------------------------------------------ 2FA

async fn ask_2fa(p: TwoFactorCallbackParams) -> Result<TwoFactorCallbackResponse> {
    if json_mode() {
        event("2fa_required", serde_json::to_value(&p)?);
        let line = util::read_line().await?;
        return Ok(parse_2fa(&line, &p));
    }
    if let Some(err) = &p.last_error {
        eprintln!("  ! {err}");
    }
    if p.sms || p.unknown {
        if !p.numbers.is_empty() {
            eprintln!("  Trusted phone numbers:");
            for n in &p.numbers {
                let sel = if Some(n.id) == p.selected_number_id { " (code sent here)" } else { "" };
                eprintln!("    [{}] {}{}", n.id, n.number_with_dial_code, sel);
            }
        }
        eprintln!("  Type the code, or: sms:<id> to text a number, devices to push to your devices, resend, abort");
    } else {
        eprintln!("  A code was sent to your Apple devices. Type it here (or: sms:<id>, resend, abort)");
    }
    let line = tokio::task::spawn_blocking(|| util::prompt("  2FA code: ")).await??;
    Ok(parse_2fa(&line, &p))
}

fn parse_2fa(line: &str, p: &TwoFactorCallbackParams) -> TwoFactorCallbackResponse {
    let l = line.trim();
    let low = l.to_lowercase();
    if low == "abort" || low == "cancel" || low.is_empty() {
        return TwoFactorCallbackResponse::Abort;
    }
    if low == "resend" {
        return TwoFactorCallbackResponse::ResendCode;
    }
    if low == "devices" || low == "push" {
        return TwoFactorCallbackResponse::SendToDevices;
    }
    if let Some(id) = low.strip_prefix("sms:").or_else(|| low.strip_prefix("sms ")) {
        if let Ok(n) = id.trim().parse::<u32>() {
            return TwoFactorCallbackResponse::SendSms(n);
        }
    }
    if low == "sms" {
        let id = p.selected_number_id.or_else(|| p.numbers.first().map(|n| n.id)).unwrap_or(1);
        return TwoFactorCallbackResponse::SendSms(id);
    }
    TwoFactorCallbackResponse::SubmitCode(l.chars().filter(|c| c.is_ascii_digit()).collect())
}

// ------------------------------------------------------------------ max certs

pub fn cert_json(c: &DevelopmentCertificate) -> serde_json::Value {
    json!({
        "name": c.name,
        "serial": c.serial_number,
        "id": c.certificate_id,
        "machine": c.machine_name,
        "machine_id": c.machine_id,
        "status": c.status,
        "expires": c.expiration_date.as_ref().map(util::plist_date),
    })
}

async fn ask_max_certs(certs: Vec<DevelopmentCertificate>) -> Result<Option<Vec<String>>> {
    if json_mode() {
        event("max_certs", json!({ "certs": certs.iter().map(cert_json).collect::<Vec<_>>() }));
        let line = util::read_line().await?;
        let v: Vec<String> = line.split(',').map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect();
        return Ok(if v.is_empty() { None } else { Some(v) });
    }
    eprintln!("  Free accounts can hold only 2 development certificates and both are taken:");
    for (i, c) in certs.iter().enumerate() {
        eprintln!(
            "    [{}] {}  machine: {}  serial: {}",
            i + 1,
            c.name.as_deref().unwrap_or("?"),
            c.machine_name.as_deref().unwrap_or("?"),
            c.serial_number.as_deref().unwrap_or("?")
        );
    }
    eprintln!("  Revoking one breaks apps signed with it (e.g. on another PC) until they're refreshed.");
    let line = tokio::task::spawn_blocking(|| util::prompt("  Which to revoke? (numbers, comma separated; empty = cancel): ")).await??;
    let mut out = vec![];
    for part in line.split(',') {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        if let Ok(i) = part.parse::<usize>()
            && i >= 1
            && i <= certs.len()
        {
            if let Some(s) = &certs[i - 1].serial_number {
                out.push(s.clone());
            }
        } else {
            out.push(part.to_string());
        }
    }
    Ok(if out.is_empty() { None } else { Some(out) })
}

// ------------------------------------------------------------------ login

pub fn resolve_email(ctx: &Ctx) -> Result<String> {
    if let Some(a) = &ctx.g.account {
        let a = a.to_lowercase();
        // allow a unique prefix: --account john
        if ctx.cfg.accounts.contains(&a) {
            return Ok(a);
        }
        let m: Vec<&String> = ctx.cfg.accounts.iter().filter(|x| x.starts_with(&a)).collect();
        if m.len() == 1 {
            return Ok(m[0].clone());
        }
        if a.contains('@') {
            return Ok(a);
        }
        bail!("no saved account matches '{a}' (see: ipasl account list)");
    }
    ctx.cfg
        .default_account
        .clone()
        .or_else(|| ctx.cfg.accounts.first().cloned())
        .context("no Apple ID yet. Add one with: ipasl account add you@example.com")
}

pub async fn anisette_url(ctx: &Ctx) -> Result<String> {
    let chosen = ctx.g.anisette.clone().or_else(|| ctx.cfg.anisette.clone());
    match chosen.as_deref() {
        Some("auto") => crate::anisette::pick_fastest().await,
        Some(u) => Ok(crate::anisette::normalize(u)),
        None => Ok(crate::anisette::DEFAULT.to_string()),
    }
}

/// Log in and return the account (no developer session yet).
pub async fn login_account(ctx: &Ctx, email: &str, allow_stored: bool) -> Result<AppleAccount> {
    let url = anisette_url(ctx).await?;
    let (password, from_store) = get_password(ctx, email, allow_stored)?;
    say(format!("Signing in as {email} (anisette: {url})"));

    let tfa = move |p: TwoFactorCallbackParams| {
        async move { ask_2fa(p).await.map_err(|e| report!("{e:#}")) }.boxed()
    };
    let res = AppleAccount::builder(email)
        .anisette_provider(crate::anisette::provider(&url, SharedSecrets(ctx.secrets.clone()))?)
        .login(&password, Box::new(tfa))
        .await
        .rc();

    let account = match res {
        Ok(a) => a,
        Err(e) => {
            let msg = format!("{e:#}");
            if from_store && (msg.contains("-20101") || msg.to_lowercase().contains("incorrect")) {
                let _ = ctx.secrets.remove(&Secrets::password_key(email));
                bail!("{msg}\n(the saved password was wrong and has been forgotten; run the command again)");
            }
            if msg.contains("-36607") || msg.to_lowercase().contains("anisette") {
                bail!("{msg}\nhint: the anisette server may be down; try --anisette auto, or: ipasl anisette reset");
            }
            return Err(e);
        }
    };

    if !from_store && !ctx.g.no_save_password {
        ctx.secrets.set(&Secrets::password_key(email), &password)?;
    }
    Ok(account)
}

/// Full login: account + developer session + sideloader with our settings.
pub async fn sideloader(ctx: &Ctx, opts: SlOpts) -> Result<(Sl, DeveloperTeam)> {
    let email = resolve_email(ctx)?;
    let mut account = login_account(ctx, &email, true).await?;
    let mut dev = DeveloperSession::from_account(&mut account).await.rc()?;

    let want = ctx.g.team.clone().or_else(|| ctx.cfg.teams.get(&email).cloned());
    if let Ok(mut g) = WANT_TEAM.lock() {
        *g = want;
    }

    // check there is at least one team now, to give a clear message
    let teams = dev.list_teams().await.rc()?;
    if teams.is_empty() {
        bail!("this Apple ID has no developer team. Sign in once at https://developer.apple.com/account and accept the agreement.");
    }

    let max_certs = max_certs_behavior(opts.revoke_oldest);

    let ext = if opts.register_all_extensions { ExtensionsBehavior::RegisterAll } else { ExtensionsBehavior::ReuseMain };

    let mut sl: Sl = SideloaderBuilder::new(dev, email.clone())
        .machine_name(util::machine_name())
        .storage(Box::new(SharedSecrets(ctx.secrets.clone())))
        .team_selection(TeamSelection::PromptOnce(pick_team))
        .max_certs_behavior(max_certs)
        .extensions_behavior(ExtensionsBehaviorSelection::Fixed(ext))
        .delete_app_after_install(true)
        .build();

    let team = sl.get_team().await.rc()?;
    say(format!(
        "Team: {} ({})",
        team.name.as_deref().unwrap_or("?"),
        team.team_id
    ));
    Ok((sl, team))
}

pub fn max_certs_behavior(revoke_oldest: bool) -> MaxCertsBehavior<MaxCertsCallbackBox> {
    if revoke_oldest {
        MaxCertsBehavior::Revoke
    } else {
        let cb: MaxCertsCallbackBox = Box::new(|certs: Vec<DevelopmentCertificate>| {
            Box::pin(async move { ask_max_certs(certs).await.map_err(|e| report!("{e:#}")) })
        });
        MaxCertsBehavior::Prompt(cb)
    }
}

pub fn team_json(t: &DeveloperTeam) -> serde_json::Value {
    json!({ "id": t.team_id, "name": t.name, "type": t.r#type, "status": t.status })
}
