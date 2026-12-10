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
const TIMEOUT: Duration = Duration::from_secs(3);

fn url() -> String {
    let server = option_env!("RENDEZVOUS_SERVER").unwrap_or("support.elvs.it");
    let host = server.split(':').next().unwrap_or(server).trim();
    format!("https://{}/elvs/techniker/einlass", host)
}

fn session_hash(session_id: u64) -> String {
    let mut h = Sha256::new();
    h.update(b"elvs-fernfreigabe\0");
    h.update(session_id.to_le_bytes());
    hex::encode(h.finalize())
}

async fn ask_once(body: &str) -> bool {
    // elvs (16.3.1): same HTTP path as the technician side (own thread with its own runtime),
    // which reaches the server; the async call from the connection task never arrived there.
    let url = url();
    let body = body.to_owned();
    let request = tokio::task::spawn_blocking(move || {
        crate::post_request_sync(url, body, "Content-Type: application/json")
    });
    match tokio::time::timeout(TIMEOUT, request).await {
        Ok(Ok(Ok(text))) => {
            let ok = serde_json::from_str::<serde_json::Value>(&text)
                .ok()
                .and_then(|v| v.get("ok").and_then(|o| o.as_bool()))
                == Some(true);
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
    log::info!("elvs: Fernfreigabe wird für {} geprüft", peer_id);
    let body = serde_json::json!({
        "ziel": Config::get_id(),
        "von": peer_id,
        "sitzung": session_hash(session_id),
    })
    .to_string();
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
