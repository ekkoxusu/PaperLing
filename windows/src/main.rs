#![cfg_attr(windows, windows_subsystem = "windows")]
#[cfg(not(windows))]
fn main() {
    println!("Use ./build.sh for the native macOS application")
}
#[cfg(windows)]
mod desktop;
#[cfg(windows)]
mod platform;
#[cfg(windows)]
fn main() -> eframe::Result<()> {
    desktop::run()
}
