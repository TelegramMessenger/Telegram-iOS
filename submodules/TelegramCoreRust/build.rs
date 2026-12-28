fn main() {
    println!("cargo:rustc-check-cfg=cfg(telegram_core_simulator)");
    println!("cargo:rerun-if-env-changed=TELEGRAM_CORE_SIMULATOR");
    if std::env::var_os("TELEGRAM_CORE_SIMULATOR").is_some_and(|id| !id.is_empty()) {
        println!("cargo:rustc-cfg=telegram_core_simulator");
    }
}
