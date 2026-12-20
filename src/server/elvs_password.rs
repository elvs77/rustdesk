//! elvs (16.5.3): the one-time password is always shown and can always be renewed.
//!
//! A customer who installs the client must be able to read out a one-time password. Settings
//! taken over from an old RustDesk / RustDesk Pro installation (or set by hand) can switch it off
//! ("accept by click only" or "permanent password only"); the main window then shows "-" and no
//! renew button. Those two values are reset here on start and checked again every minute. All other
//! choices (password and/or click, fixed password in addition) stay as they are.

use hbb_common::{config::Config, log};
use std::time::Duration;

const APPROVE_MODE: &str = "approve-mode";
const VERIFICATION_METHOD: &str = "verification-method";

fn enforce() {
    if Config::get_option(APPROVE_MODE) == "click" {
        log::info!("elvs: approve-mode click -> password and click (Einmalpasswort Pflicht)");
        Config::set_option(APPROVE_MODE.to_owned(), String::new());
    }
    if Config::get_option(VERIFICATION_METHOD) == "use-permanent-password" {
        log::info!("elvs: verification-method permanent only -> both (Einmalpasswort Pflicht)");
        Config::set_option(VERIFICATION_METHOD.to_owned(), String::new());
    }
}

pub fn start() {
    if !crate::common::is_elvs_update_channel() {
        return;
    }
    if let Err(err) = std::thread::Builder::new()
        .name("elvs-password".into())
        .spawn(|| loop {
            enforce();
            std::thread::sleep(Duration::from_secs(60));
        })
    {
        log::warn!("elvs: password check not started: {err}");
    }
}
