//! elvs (16.5.3): the one-time password is always shown and can always be renewed.
//!
//! A customer who installs the client must be able to read out a one-time password. Settings
//! taken over from an old RustDesk / RustDesk Pro installation (or set by hand) can switch it off
//! ("accept by click only" or "permanent password only"); the main window then shows "-" and no
//! renew button. Those two values are reset here on start and checked again every minute. All other
//! choices (password and/or click, fixed password in addition) stay as they are.
//!
//! elvs (16.8.3): a fixed (permanent) password from an earlier installation is cleared once, on the
//! first start of this version. A password that is set afterwards on purpose is not touched.

use hbb_common::{
    config::{Config, Status},
    log,
};
use std::time::Duration;

const APPROVE_MODE: &str = "approve-mode";
const VERIFICATION_METHOD: &str = "verification-method";
const OLD_PASSWORD_REMOVED: &str = "elvs-old-password-removed";

/// Runs once per computer. The mark is kept in the status file and not in the options, because
/// the options are replaced as a whole by the settings window and the server sync. It is only
/// set after the password is really gone, so a failed attempt is repeated a minute later.
fn remove_old_fixed_password() {
    if Status::get(OLD_PASSWORD_REMOVED) == "Y" {
        return;
    }
    let had_password = !Config::get_local_permanent_password_storage_and_salt()
        .0
        .is_empty();
    if had_password {
        if !Config::set_permanent_password("") {
            log::warn!("elvs: old fixed password could not be removed, trying again");
            return;
        }
        log::info!("elvs: old fixed password removed (one-time password and click stay)");
    }
    Status::set(OLD_PASSWORD_REMOVED, "Y".to_owned());
}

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
            remove_old_fixed_password();
            enforce();
            std::thread::sleep(Duration::from_secs(60));
        })
    {
        log::warn!("elvs: password check not started: {err}");
    }
}
