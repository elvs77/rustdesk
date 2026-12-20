//! elvs (16.5.2, Sicherheitspunkt A2): strenge Anfragen an die eigene Prüfstelle.
//!
//! Alle Anfragen des Techniker-Modus und die Fernfreigabe-Abfrage (`einlass`) des Kunden-Clients
//! laufen hierüber und nicht mehr über `post_request`:
//!
//! * Öffentlich nur HTTPS mit gültigem Zertifikat (strenger HTTP-Client aus hbbs_http). Kein
//!   Rückfall auf "ungültiges Zertifikat annehmen" und kein Rückfall auf den TCP-Proxy des
//!   Rendezvous-Servers (dort prüft RustDesk den Server-Schlüssel nicht streng, Fehler B1).
//! * Jede Antwort muss vom Server signiert sein (Ed25519, Kopfzeile `X-Elvs-Signatur`). Signiert
//!   wird "elvs-techniker-v1\n" + Aktion + "\n" + Nonce + "\n" + Antwort-Body. Die Nonce ist für
//!   jede Anfrage neu und zufällig, eine alte Antwort lässt sich also nicht wieder einspielen.
//!   Der öffentliche Schlüssel ist fest im Client; der private liegt nur auf ovhvm25.
//!
//! Der RustDesk-Kern wird dafür nicht verändert.

use hbb_common::{
    sodiumoxide::{
        base64,
        crypto::sign,
        randombytes::randombytes,
    },
    tokio,
};
use std::time::Duration;

/// Öffentlicher Antwort-Schlüssel der Prüfstelle (Ed25519, 32 Byte, Base64).
/// Auf ovhvm25: `sudo elvs-techniker antwort-schluessel`
const ANTWORT_SCHLUESSEL: &str = match option_env!("ELVS_ANTWORT_SCHLUESSEL") {
    Some(k) => k,
    None => "/YOYONH6ZQHSviw3ON9lR4gq9MQr4BDjhnDrAJmqCN8=",
};

const TIMEOUT: Duration = Duration::from_secs(12);

/// elvs (16.7, Pruefung C2): eigene CA des internen Zugangs (ovhvm25, 172.16.74.34:21121). Der
/// interne Weg nimmt nur Server mit einem Zertifikat dieser CA an; der CA-Schluessel ist geloescht.
/// Auf ovhvm25: `elvs-techniker.py intern-zertifikat` zeigt die Pruefsumme.
const INTERN_CA: &str = "-----BEGIN CERTIFICATE-----\nMIIBsDCCAVWgAwIBAgIUck2GHqESGjliN5sue+y9Po9XATgwCgYIKoZIzj0EAwIw\nJTEjMCEGA1UEAwwaZWx2cyBGZXJud2FydHVuZyBpbnRlcm4gQ0EwHhcNMjYxMjIw\nMjI0NzA4WhcNMzYxMjE3MjI0NzA4WjAlMSMwIQYDVQQDDBplbHZzIEZlcm53YXJ0\ndW5nIGludGVybiBDQTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABDSHwmm9cKWd\nLI42gfRWHFL6KRhI5YSzWILiGzZG7R6X1CmMH3liIu4BSbgW+/cOBA8PLQFa5EUD\n7175isTIZSSjYzBhMB0GA1UdDgQWBBTTyuyQ2eMhPzm/jTAgb6abEMCltDAfBgNV\nHSMEGDAWgBTTyuyQ2eMhPzm/jTAgb6abEMCltDAPBgNVHRMBAf8EBTADAQH/MA4G\nA1UdDwEB/wQEAwICBDAKBggqhkjOPQQDAgNJADBGAiEA0S33PXV+NnOCm5fmE5xW\nvrv6a7x5lo7G5LiJans2pnsCIQDvhZAzHSiRgdFRH7AYpVkEMDAKvAl1mRykl7IZ\nJzZoUA==\n-----END CERTIFICATE-----\n";

fn public_key() -> Option<sign::PublicKey> {
    let raw = base64::decode(ANTWORT_SCHLUESSEL.trim(), base64::Variant::Original).ok()?;
    sign::PublicKey::from_slice(&raw)
}

fn nonce() -> String {
    hex::encode(randombytes(16))
}

fn signed_message(action: &str, nonce: &str, body: &[u8]) -> Vec<u8> {
    let mut m = Vec::with_capacity(body.len() + 64);
    m.extend_from_slice(b"elvs-techniker-v1\n");
    m.extend_from_slice(action.as_bytes());
    m.push(b'\n');
    m.extend_from_slice(nonce.as_bytes());
    m.push(b'\n');
    m.extend_from_slice(body);
    m
}

fn verify(action: &str, nonce: &str, body: &[u8], signature: Option<&str>) -> bool {
    let (Some(pk), Some(signature)) = (public_key(), signature) else {
        return false;
    };
    let Ok(raw) = base64::decode(signature.trim(), base64::Variant::Original) else {
        return false;
    };
    let Ok(sig) = sign::Signature::from_bytes(&raw) else {
        return false;
    };
    sign::verify_detached(&sig, &signed_message(action, nonce, body), &pk)
}

#[derive(Debug)]
pub enum Fehler {
    /// Server nicht erreichbar (Netz, Zertifikat, Zeitüberschreitung).
    Netz(String),
    /// Antwort kam, ist aber nicht vom eigenen Server signiert.
    NichtEcht,
    /// Antwort ist kein JSON.
    Format,
}

impl std::fmt::Display for Fehler {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Fehler::Netz(e) => write!(f, "Server nicht erreichbar: {}", e),
            Fehler::NichtEcht => write!(f, "Antwort vom Server ist nicht echt (Signatur fehlt oder falsch)"),
            Fehler::Format => write!(f, "Unerwartete Antwort vom Server"),
        }
    }
}

fn intern_client() -> Result<reqwest::Client, Fehler> {
    let ca = reqwest::Certificate::from_pem(INTERN_CA.as_bytes())
        .map_err(|e| Fehler::Netz(format!("{}", e)))?;
    reqwest::Client::builder()
        .use_rustls_tls()
        .tls_built_in_root_certs(false)
        .add_root_certificate(ca)
        .no_proxy()
        .connect_timeout(Duration::from_secs(3))
        .build()
        .map_err(|e| Fehler::Netz(format!("{}", e)))
}

async fn post_async(
    url: &str,
    action: &str,
    mut body: serde_json::Value,
    intern: bool,
) -> Result<serde_json::Value, Fehler> {
    let nonce = nonce();
    if let Some(map) = body.as_object_mut() {
        map.insert("nonce".to_owned(), serde_json::Value::String(nonce.clone()));
    }
    if !url.starts_with("https://") {
        return Err(Fehler::Netz("ungültige Adresse".to_owned()));
    }
    let client = if intern {
        intern_client()?
    } else {
        crate::hbbs_http::create_http_client_async_with_url_strict(url)
            .await
            .map_err(|e| Fehler::Netz(e.to_string()))?
    };
    let resp = client
        .post(url)
        .header("Content-Type", "application/json")
        .body(body.to_string())
        .timeout(TIMEOUT)
        .send()
        .await
        .map_err(|e| Fehler::Netz(format!("{}", e)))?;
    let signature = resp
        .headers()
        .get("X-Elvs-Signatur")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_owned());
    let bytes = resp.bytes().await.map_err(|e| Fehler::Netz(format!("{}", e)))?;
    if !verify(action, &nonce, &bytes, signature.as_deref()) {
        hbb_common::log::warn!("elvs: Antwort auf {} nicht echt signiert, verworfen", action);
        return Err(Fehler::NichtEcht);
    }
    serde_json::from_slice::<serde_json::Value>(&bytes).map_err(|_| Fehler::Format)
}

#[tokio::main(flavor = "current_thread")]
async fn post_blocking(
    url: String,
    action: String,
    body: serde_json::Value,
    intern: bool,
) -> Result<serde_json::Value, Fehler> {
    post_async(&url, &action, body, intern).await
}

/// Blockierend, in einem eigenen Thread mit eigener Laufzeit (darf auch aus einer
/// tokio-Aufgabe über spawn_blocking aufgerufen werden).
pub fn post(base_url: &str, action: &str, body: serde_json::Value) -> Result<serde_json::Value, Fehler> {
    post_mit(base_url, action, body, false)
}

/// elvs (16.7): interner Zugang, nur TLS mit dem fest eingebauten Zertifikat (INTERN_CA).
pub fn post_intern(
    base_url: &str,
    action: &str,
    body: serde_json::Value,
) -> Result<serde_json::Value, Fehler> {
    post_mit(base_url, action, body, true)
}

fn post_mit(
    base_url: &str,
    action: &str,
    body: serde_json::Value,
    intern: bool,
) -> Result<serde_json::Value, Fehler> {
    let url = format!("{}{}", base_url, action);
    let action = action.to_owned();
    std::thread::spawn(move || post_blocking(url, action, body, intern))
        .join()
        .unwrap_or_else(|_| Err(Fehler::Netz("interner Fehler".to_owned())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn intern_ca_ist_lesbar() {
        assert!(reqwest::Certificate::from_pem(INTERN_CA.as_bytes()).is_ok());
    }

    #[test]
    fn signatur_wird_geprueft() {
        let (pk, sk) = sign::gen_keypair();
        let body = br#"{"ok":true}"#;
        let msg = signed_message("einlass", "abc", body);
        let sig = sign::sign_detached(&msg, &sk);
        assert!(sign::verify_detached(&sig, &msg, &pk));
        let anders = signed_message("einlass", "abd", body);
        assert!(!sign::verify_detached(&sig, &anders, &pk));
    }
}
