//! elvs (16.2): Techniker-Modus.
//!
//! Without an unlock the main window shows the customer view (the "incoming only" layout:
//! logo, ID, password). The technician unlocks the full client with the 6-digit code of his
//! authenticator app. The code is checked by the own server (https://<rendezvous host>/elvs/techniker/),
//! which keeps the authenticator secret; the client only stores the random token it returns.
//!
//! - "dauerhaft" (own computers): the token stays until it is removed; the server drops it after
//!   30 days without use.
//! - otherwise (customer PCs): the unlock ends 10 minutes after the last activity in the client
//!   window and the customer view is back.

use hbb_common::{
    config::{Config, LocalConfig},
    log,
};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
    time::{Instant, SystemTime, UNIX_EPOCH},
};

const OPT_TOKEN: &str = "elvs-tech-token";
const OPT_PERMANENT: &str = "elvs-tech-dauerhaft";
const OPT_LAST: &str = "elvs-tech-zuletzt";
const OPT_TECH: &str = "elvs-tech-techniker";
const OPT_NAME: &str = "elvs-tech-name";
const IDLE_SECS: u64 = 10 * 60;
const TOUCH_EVERY_SECS: u64 = 30;
const CHECK_EVERY_SECS: u64 = 5 * 60;

#[derive(Default)]
struct Status {
    busy: bool,
    error: String,
}

lazy_static::lazy_static! {
    static ref STATUS: Mutex<Status> = Default::default();
    static ref LAST_CHECK: Mutex<Option<Instant>> = Default::default();
}
static CHECKING: AtomicBool = AtomicBool::new(false);

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn base_url() -> String {
    let server = option_env!("RENDEZVOUS_SERVER").unwrap_or("support.elvs.it");
    let host = server.split(':').next().unwrap_or(server).trim();
    format!("https://{}/elvs/techniker/", host)
}

/// elvs (16.5): the customer list is only served inside the own network (home network or VPN,
/// through the IPsec tunnel to the server), never through the public address.
fn intern_url() -> String {
    option_env!("ELVS_TECHNIKER_INTERN")
        .unwrap_or("https://172.16.74.34:21121/elvs/techniker/")
        .to_owned()
}

fn request_intern(action: &'static str, body: serde_json::Value) -> Result<serde_json::Value, String> {
    // elvs (16.5.2, A2): only signed answers from the own server count.
    // elvs (16.7, C2): TLS with the own pinned certificate, the token never goes out in clear
    match crate::elvs_signed::post_intern(&intern_url(), action, body) {
        Ok(v) => Ok(v),
        Err(crate::elvs_signed::Fehler::Netz(_)) => {
            Err("Nur im eigenen Netz oder über VPN erreichbar".to_owned())
        }
        Err(e) => Err(e.to_string()),
    }
}

/// POST to the server in a thread of its own (post_request_sync starts its own runtime).
fn request(action: &'static str, body: serde_json::Value) -> Result<serde_json::Value, String> {
    // elvs (16.5.2, A2): strict HTTPS without TCP-proxy fallback, answers must be signed.
    crate::elvs_signed::post(&base_url(), action, body).map_err(|e| e.to_string())
}

fn answer_error(v: &serde_json::Value) -> String {
    v.get("fehler")
        .and_then(|f| f.as_str())
        .unwrap_or("Abgelehnt")
        .to_owned()
}

fn token() -> String {
    LocalConfig::get_option(OPT_TOKEN)
}

fn is_permanent() -> bool {
    LocalConfig::get_option(OPT_PERMANENT) == "Y"
}

fn clear() {
    for k in [OPT_TOKEN, OPT_PERMANENT, OPT_LAST, OPT_TECH, OPT_NAME] {
        LocalConfig::set_option(k.to_owned(), "".to_owned());
    }
    if let Ok(mut c) = LAST_CHECK.lock() {
        *c = None;
    }
}

fn last_activity() -> u64 {
    LocalConfig::get_option(OPT_LAST)
        .parse::<u64>()
        .unwrap_or(0)
}

/// True while the full client (technician view) is unlocked on this computer.
pub fn is_active() -> bool {
    let token = token();
    if token.is_empty() {
        return false;
    }
    if !is_permanent() && now().saturating_sub(last_activity()) > IDLE_SECS {
        log::info!("elvs: Techniker-Modus nach 10 Minuten ohne Aktivität beendet");
        clear();
        return false;
    }
    check_in_background(token);
    true
}

/// The main window shows the customer view ("incoming only" layout).
pub fn customer_view() -> bool {
    !is_active()
}

fn check_in_background(token: String) {
    let due = match LAST_CHECK.lock() {
        Ok(c) => c.map_or(true, |t| t.elapsed().as_secs() >= CHECK_EVERY_SECS),
        Err(_) => false,
    };
    if !due || CHECKING.swap(true, Ordering::SeqCst) {
        return;
    }
    std::thread::spawn(move || {
        match request("pruefen", serde_json::json!({ "token": token })) {
            Ok(v) if v.get("ok").and_then(|o| o.as_bool()) == Some(true) => {
                if let Ok(mut c) = LAST_CHECK.lock() {
                    *c = Some(Instant::now());
                }
            }
            Ok(v) => {
                log::info!(
                    "elvs: Techniker-Freischaltung abgelehnt: {}",
                    answer_error(&v)
                );
                if LocalConfig::get_option(OPT_TOKEN) == token {
                    clear();
                }
            }
            Err(e) => {
                // Server not reachable: keep the unlock, try again later.
                log::warn!("elvs: Techniker-Freischaltung nicht geprüft: {}", e);
                if let Ok(mut c) = LAST_CHECK.lock() {
                    *c = Some(Instant::now());
                }
            }
        }
        CHECKING.store(false, Ordering::SeqCst);
    });
}

fn touch() {
    if token().is_empty() || is_permanent() {
        return;
    }
    let now = now();
    let last = last_activity();
    if now.saturating_sub(last) <= IDLE_SECS && now.saturating_sub(last) >= TOUCH_EVERY_SECS {
        LocalConfig::set_option(OPT_LAST.to_owned(), now.to_string());
    }
}

fn unlock(value: &str) {
    let args = serde_json::from_str::<serde_json::Value>(value).unwrap_or_default();
    let code: String = args
        .get("code")
        .and_then(|c| c.as_str())
        .unwrap_or_default()
        .chars()
        .filter(|c| c.is_ascii_digit())
        .collect();
    let name = args
        .get("name")
        .and_then(|c| c.as_str())
        .unwrap_or_default()
        .trim()
        .to_owned();
    let permanent = args.get("dauerhaft").and_then(|c| c.as_bool()) == Some(true);
    if let Ok(mut s) = STATUS.lock() {
        if s.busy {
            return;
        }
        s.busy = true;
        s.error.clear();
    }
    std::thread::spawn(move || {
        let body = serde_json::json!({
            "code": code,
            "name": name,
            "geraet": crate::ui_interface::get_id(),
            "dauerhaft": permanent,
        });
        // elvs (16.7, C1): trusting a computer permanently only inside the own network / VPN
        let answer = if permanent {
            request_intern("freischalten", body)
        } else {
            request("freischalten", body)
        };
        let error = match answer {
            Ok(v) => match v.get("token").and_then(|t| t.as_str()) {
                Some(t) if v.get("ok").and_then(|o| o.as_bool()) == Some(true) => {
                    LocalConfig::set_option(OPT_TOKEN.to_owned(), t.to_owned());
                    LocalConfig::set_option(
                        OPT_PERMANENT.to_owned(),
                        if permanent { "Y" } else { "" }.to_owned(),
                    );
                    LocalConfig::set_option(OPT_LAST.to_owned(), now().to_string());
                    LocalConfig::set_option(
                        OPT_TECH.to_owned(),
                        v.get("techniker")
                            .and_then(|t| t.as_str())
                            .unwrap_or_default()
                            .to_owned(),
                    );
                    LocalConfig::set_option(OPT_NAME.to_owned(), name);
                    if let Ok(mut c) = LAST_CHECK.lock() {
                        *c = Some(Instant::now());
                    }
                    log::info!(
                        "elvs: Techniker-Modus freigeschaltet (dauerhaft: {})",
                        permanent
                    );
                    String::new()
                }
                _ => answer_error(&v),
            },
            Err(e) => e,
        };
        if let Ok(mut s) = STATUS.lock() {
            s.busy = false;
            s.error = error;
        }
    });
}

fn lock() {
    let token = token();
    clear();
    if !token.is_empty() {
        std::thread::spawn(move || {
            let _ = request("entfernen", serde_json::json!({ "token": token }));
        });
    }
}

fn status() -> String {
    let (busy, error) = match STATUS.lock() {
        Ok(s) => (s.busy, s.error.clone()),
        Err(_) => (false, String::new()),
    };
    serde_json::json!({
        "aktiv": is_active(),
        "dauerhaft": is_permanent(),
        "techniker": LocalConfig::get_option(OPT_TECH),
        "name": LocalConfig::get_option(OPT_NAME),
        "busy": busy,
        "fehler": error,
    })
    .to_string()
}

fn list() -> String {
    let token = token();
    if token.is_empty() {
        return serde_json::json!({ "ok": false, "fehler": "Nicht freigeschaltet" }).to_string();
    }
    match request_intern("liste", serde_json::json!({ "token": token })) {
        Ok(v) => v.to_string(),
        Err(e) => serde_json::json!({ "ok": false, "fehler": e }).to_string(),
    }
}

fn remove(id: &str) -> String {
    let token = token();
    match request_intern("entfernen", serde_json::json!({ "token": token, "id": id })) {
        Ok(v) => v.to_string(),
        Err(e) => serde_json::json!({ "ok": false, "fehler": e }).to_string(),
    }
}

/// elvs (16.5): customer devices with group and online state (only on permanently trusted
/// technician computers, checked by the server).
fn customers() -> String {
    let token = token();
    if token.is_empty() {
        return serde_json::json!({ "ok": false, "fehler": "Nicht freigeschaltet" }).to_string();
    }
    match request_intern("kunden", serde_json::json!({ "token": token })) {
        Ok(v) => v.to_string(),
        Err(e) => serde_json::json!({ "ok": false, "fehler": e }).to_string(),
    }
}

/// elvs (16.5): assign a device to a group and/or give it a display name.
/// `value` is JSON: {"schluessel": "...", "gruppe": "...", "name": "..."}.
fn set_group(value: &str) -> String {
    let mut body = match serde_json::from_str::<serde_json::Value>(value) {
        Ok(serde_json::Value::Object(m)) => m,
        _ => return serde_json::json!({ "ok": false, "fehler": "Angaben fehlen" }).to_string(),
    };
    body.insert("token".to_owned(), serde_json::Value::String(token()));
    match request_intern("gruppe", serde_json::Value::Object(body)) {
        Ok(v) => v.to_string(),
        Err(e) => serde_json::json!({ "ok": false, "fehler": e }).to_string(),
    }
}

/// elvs (16.6): note of a device for the hint on connect ({"id": ...}), and the session report
/// after a connection ({"id","text","abrechnung","rabatt","minuten"}). Both only internal.
fn intern_with_token(action: &'static str, value: &str) -> String {
    let mut body = match serde_json::from_str::<serde_json::Value>(value) {
        Ok(serde_json::Value::Object(m)) => m,
        _ => return serde_json::json!({ "ok": false, "fehler": "Angaben fehlen" }).to_string(),
    };
    let token = token();
    if token.is_empty() {
        return serde_json::json!({ "ok": false, "fehler": "Nicht freigeschaltet" }).to_string();
    }
    body.insert("token".to_owned(), serde_json::Value::String(token));
    match request_intern(action, serde_json::Value::Object(body)) {
        Ok(v) => v.to_string(),
        Err(e) => serde_json::json!({ "ok": false, "fehler": e }).to_string(),
    }
}

const SESSION_FILE: &str = "elvs_sitzung";
const SESSION_MARK_SECS: u64 = 15;

/// Connection manager (16.2.1): while an accepted session runs on this computer, it writes the
/// time into a small file every 15 seconds. The main window reads it: during the session and
/// 10 minutes after it all settings of the client are open (the technician area stays hidden).
pub fn start_session_marker() {
    std::thread::spawn(|| loop {
        let state = crate::ui_cm_interface::get_clients_state();
        let active = serde_json::from_str::<Vec<serde_json::Value>>(&state)
            .unwrap_or_default()
            .iter()
            .any(|c| {
                c.get("authorized").and_then(|v| v.as_bool()) == Some(true)
                    && c.get("disconnected").and_then(|v| v.as_bool()) != Some(true)
            });
        if active {
            if let Err(e) = std::fs::write(Config::path(SESSION_FILE), now().to_string()) {
                log::warn!("elvs: Sitzungsmarke nicht geschrieben: {}", e);
            }
        }
        std::thread::sleep(std::time::Duration::from_secs(SESSION_MARK_SECS));
    });
}

/// An accepted session runs on this computer, or ended less than 10 minutes ago.
pub fn session_active() -> bool {
    std::fs::read_to_string(Config::path(SESSION_FILE))
        .ok()
        .and_then(|s| s.trim().parse::<u64>().ok())
        .map_or(false, |t| now().saturating_sub(t) <= IDLE_SECS)
}

/// Keys for main_get_common. "elvs-tech-liste", "elvs-tech-kunden", "elvs-tech-gruppe:<json>" and "elvs-tech-entfernen:<id>" do network
/// requests and must only be used on the asynchronous FFI path.
pub fn get_common(key: &str) -> Option<String> {
    match key {
        "elvs-tech-aktiv" => Some(is_active().to_string()),
        "elvs-tech-sitzung" => Some(session_active().to_string()),
        "elvs-tech-status" => Some(status()),
        "elvs-tech-liste" => Some(list()),
        "elvs-tech-kunden" => Some(customers()),
        _ => {
            if let Some(v) = key.strip_prefix("elvs-tech-gruppe:") {
                return Some(set_group(v));
            }
            if let Some(id) = key.strip_prefix("elvs-tech-notiz-holen:") {
                let body = serde_json::json!({ "id": id }).to_string();
                return Some(intern_with_token("notiz", &body));
            }
            if let Some(v) = key.strip_prefix("elvs-tech-bericht:") {
                return Some(intern_with_token("bericht", v));
            }
            key.strip_prefix("elvs-tech-entfernen:").map(remove)
        }
    }
}

/// Keys for main_set_common. Returns true when the key belongs to the Techniker-Modus.
pub fn set_common(key: &str, value: &str) -> bool {
    match key {
        "elvs-tech-freischalten" => unlock(value),
        "elvs-tech-sperren" => lock(),
        "elvs-tech-aktivitaet" => touch(),
        _ => return false,
    }
    true
}

/// elvs (16.3): hash of the session id the controller picked for this window. The customer
/// receives the same session id over the encrypted connection and asks the server with it.
fn remote_grant_session(session_id: u64) -> String {
    use sha2::{Digest, Sha256};
    let mut h = Sha256::new();
    h.update(b"elvs-fernfreigabe\0");
    h.update(session_id.to_le_bytes());
    hex::encode(h.finalize())
}

/// elvs (16.3): an unlocked technician asks the server to let this connection in without a
/// click on the customer side (needed when nobody sits at the computer, e.g. evening maintenance).
pub fn request_remote_grant(target: &str, my_id: &str, session_id: u64) {
    let token = token();
    if token.is_empty() || !is_active() {
        return;
    }
    let body = serde_json::json!({
        "token": token,
        "ziel": target,
        "von": my_id,
        "sitzung": remote_grant_session(session_id),
    });
    // elvs (16.7, C1): remote grants only inside the own network / VPN
    std::thread::spawn(move || match request_intern("fernfreigabe", body) {
        Ok(v) if v.get("ok").and_then(|o| o.as_bool()) == Some(true) => {
            log::info!("elvs: Fernfreigabe angefordert");
        }
        Ok(v) => log::info!("elvs: Fernfreigabe abgelehnt: {}", answer_error(&v)),
        Err(e) => log::warn!("elvs: Fernfreigabe nicht angefordert: {}", e),
    });
}

/// elvs (16.3.1): name the customer sees in the connection window while this computer is in
/// technician mode, instead of the Windows user name.
pub fn display_name() -> Option<String> {
    if token().is_empty() || !is_active() {
        return None;
    }
    let shown = LocalConfig::get_option("elvs-tech-anzeige");
    if !shown.trim().is_empty() {
        return Some(shown.trim().to_owned());
    }
    match LocalConfig::get_option(OPT_TECH).trim() {
        "" => None,
        "Elvis" => Some("Elvis Hrsto".to_owned()),
        other => Some(other.to_owned()),
    }
}
