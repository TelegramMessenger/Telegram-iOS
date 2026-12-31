use std::{env, path::PathBuf, process::Command};

const DEFINES: &[&str] = &[
    "SQLITE_HAS_CODEC=1",
    "SQLITE_EXTRA_INIT=sqlcipher_extra_init",
    "SQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown",
    "SQLITE_THREADSAFE=1",
    "SQLITE_TEMP_STORE=2",
    "SQLITE_ENABLE_FTS5=1",
    "HAVE_USLEEP=1",
    "SQLITE_DEFAULT_MEMSTATUS=0",
    "SQLITE_OMIT_LOAD_EXTENSION=1",
    "SQLITE_OMIT_DECLTYPE=1",
    "SQLITE_OMIT_PROGRESS_CALLBACK=1",
    "SQLITE_OMIT_DEPRECATED=1",
    "NDEBUG=1",
    "SQLITE_MAX_MMAP_SIZE=0",
];

fn run(command: &mut Command) {
    let status = command.status().unwrap_or_else(|e| panic!("{command:?}: {e}"));
    assert!(status.success(), "{command:?}: {status}");
}

fn main() {
    let source = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap()).join("../../sqlcipher");
    let output = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let apple = env::var("CARGO_CFG_TARGET_VENDOR").as_deref() == Ok("apple");
    let object = output.join("sqlite3.o");
    let compiler = env::var_os("CC").unwrap_or_else(|| "cc".into());
    let mut compile = Command::new(compiler);
    compile.args(["-c", "-O2", "-w", "-fPIC"]);
    compile.arg("-I").arg(source.join("PublicHeaders"));
    compile.arg("-I").arg(source.join("PublicHeaders/sqlcipher"));
    for define in DEFINES {
        compile.arg(format!("-D{define}"));
    }
    compile.arg(if apple { "-DSQLCIPHER_CRYPTO_CC=1" } else { "-DSQLCIPHER_CRYPTO_OPENSSL=1" });
    run(compile.arg(source.join("Sources/sqlite3.c")).arg("-o").arg(&object));
    let archive = output.join("libpostbox_sqlcipher.a");
    let _ = std::fs::remove_file(&archive);
    run(Command::new(env::var_os("AR").unwrap_or_else(|| "ar".into())).arg("crs").arg(&archive).arg(&object));
    println!("cargo:rustc-link-search=native={}", output.display());
    println!("cargo:rustc-link-lib=static=postbox_sqlcipher");
    if apple {
        println!("cargo:rustc-link-lib=framework=Security");
        println!("cargo:rustc-link-lib=framework=Foundation");
    } else {
        println!("cargo:rustc-link-lib=dylib=crypto");
    }
    println!("cargo:rerun-if-changed={}", source.join("Sources/sqlite3.c").display());
    println!("cargo:rerun-if-changed=build.rs");
}
