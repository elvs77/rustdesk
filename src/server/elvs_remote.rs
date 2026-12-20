//! elvs (16.3): Fernfreigabe.
//!
//! An unlocked technician client (Techniker-Modus, authenticator code) registers each new
//! connection at the own server (`fernfreigabe`): target id, its own id and a hash of the random
//! session id of this window. The customer client asks the server (`einlass`) with the same three
//! values before it would show the "Akzeptieren" dialog. The server answers yes only once and only
//! within two minutes. The session id travels between the two clients over the encrypted
//! connection only, so nobody else can present it. The customer still sees the connection window
//! and can end it with "Trennen".

use hbb_common::{config::Config, log, tokio};
use sha2::{Digest, Sha256};
use std::time::Duration;

const ATTEMPTS: usize = 2;
const RETRY_AFTER: Duration = Duration::from_millis(1200);
const TIMEOUT: Duration = Duration::from_secs(6);
/// elvs (16.7, Pruefung C7): a stranger trying many connections must not make this computer
/// ask the server for every attempt; at most this many checks per minute.
const MAX_CHECKS_PER_MINUTE: usize = 20;

lazy_static::lazy_static! {
    static ref RECENT_CHECKS: std::sync::Mutex<std::collections::VecDeque<std::time::Instant>> =
        Default::default();
}

fn within_rate() -> bool {
    let Ok(mut recent) = RECENT_CHECKS.lock() else {
        return false;
    };
    while recent
        .front()
        .is_some_and(|t| t.elapsed() > Duration::from_secs(60))
    {
        recent.pop_front();
    }
    if recent.len() >= MAX_CHECKS_PER_MINUTE {
        return false;
    }
    recent.push_back(std::time::Instant::now());
    true
}

fn base_url() -> String {
    let server = option_env!("RENDEZVOUS_SERVER").unwrap_or("support.elvs.it");
    let host = server.split(':').next().unwrap_or(server).trim();
    format!("https://{}/elvs/techniker/", host)
}

fn session_hash(session_id: u64) -> String {
    let mut h = Sha256::new();
    h.update(b"elvs-fernfreigabe\0");
    h.update(session_id.to_le_bytes());
    hex::encode(h.finalize())
}

async fn ask_once(body: &serde_json::Value) -> bool {
    // elvs (16.5.2, A2): strict HTTPS, no TCP-proxy fallback, answer must be signed by ovhvm25.
    let base = base_url();
    let body = body.clone();
    let request =
        tokio::task::spawn_blocking(move || crate::elvs_signed::post(&base, "einlass", body));
    match tokio::time::timeout(TIMEOUT, request).await {
        Ok(Ok(Ok(v))) => {
            let ok = v.get("ok").and_then(|o| o.as_bool()) == Some(true);
            log::info!("elvs: Fernfreigabe geprüft, Antwort: {}", if ok { "ja" } else { "nein" });
            ok
        }
        Ok(Ok(Err(e))) => {
            log::warn!("elvs: Fernfreigabe nicht geprüft: {}", e);
            false
        }
        Ok(Err(e)) => {
            log::warn!("elvs: Fernfreigabe nicht geprüft: {}", e);
            false
        }
        Err(_) => {
            log::warn!("elvs: Fernfreigabe nicht geprüft: keine Antwort");
            false
        }
    }
}

/// True when the technician `peer_id` registered this session at the server.
pub async fn check(peer_id: &str, session_id: u64) -> bool {
    if !crate::common::is_elvs_update_channel() || peer_id.is_empty() || session_id == 0 {
        log::info!(
            "elvs: Fernfreigabe übersprungen (Kanal {}, Techniker-ID leer {}, Sitzung 0 {})",
            crate::common::is_elvs_update_channel(),
            peer_id.is_empty(),
            session_id == 0
        );
        return false;
    }
    if !within_rate() {
        hbb_common::throttled_log!(
            Duration::from_secs(60),
            warn,
            "elvs: Fernfreigabe nicht geprüft, zu viele Anfragen"
        );
        return false;
    }
    log::info!("elvs: Fernfreigabe wird für {} geprüft", peer_id);
    let body = serde_json::json!({
        "ziel": Config::get_id(),
        "von": peer_id,
        "sitzung": session_hash(session_id),
    });
    for attempt in 0..ATTEMPTS {
        if attempt > 0 {
            tokio::time::sleep(RETRY_AFTER).await;
        }
        if ask_once(&body).await {
            return true;
        }
    }
    false
}
