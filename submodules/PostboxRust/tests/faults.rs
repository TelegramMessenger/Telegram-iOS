use serde_json::{json, Value};
use std::{
    fs::{self, File},
    process::Command,
    time::Duration,
};
use wait_timeout::ChildExt;

#[path = "faults/clock.rs"]
mod clock;
#[path = "faults/io.rs"]
mod io;
#[path = "faults/positional.rs"]
mod positional;

fn fault(op: Value, name: &str) -> Value {
    let root = tempfile::tempdir().unwrap();
    let path = |item: &str| root.path().join(item);
    fs::create_dir(path("db")).unwrap();
    let id = std::thread::current().name().unwrap().to_string();
    let request = json!({"version":1,"case":id,"step":1,"op":op});
    fs::write(path("in"), format!("{request}\n")).unwrap();
    let group = if name.is_empty() { "control" } else { name };
    let profiles = std::path::PathBuf::from(std::env::var_os("POSTBOX_FAULT_PROFILES").unwrap());
    let mut child = Command::new(std::env::var_os("POSTBOX_FAULT_PROBE").unwrap())
        .arg(path("db"))
        .arg("create")
        .env("TMPDIR", root.path())
        .env(
            "LLVM_PROFILE_FILE",
            profiles.join(format!("{group}.%p-%m.profraw")),
        )
        .env("POSTBOX_FAULT", name)
        .env("SWIFT_BACKTRACE", "enable=no")
        .stdin(File::open(path("in")).unwrap())
        .stdout(File::create(path("out")).unwrap())
        .stderr(File::create(path("err")).unwrap())
        .spawn()
        .unwrap();
    let status = child
        .wait_timeout(Duration::from_secs(60))
        .unwrap()
        .unwrap_or_else(|| {
            let _ = child.kill();
            child.wait().unwrap();
            panic!("probe timed out for {request}")
        });
    let err = fs::read_to_string(path("err")).unwrap();
    assert!(status.success(), "{request} {status}: {err}");
    let markers: Vec<_> = err
        .lines()
        .filter_map(|l| l.strip_prefix("FAULT "))
        .collect();
    let expected: Vec<_> = (!name.is_empty()).then_some(name).into_iter().collect();
    assert_eq!(markers, expected, "{request}: {err}");
    let mut reply: Value = serde_json::from_slice(&fs::read(path("out")).unwrap()).unwrap();
    let reads = reply.as_object_mut().unwrap().remove("reads").unwrap();
    assert_eq!(
        reply,
        json!({"version":1,"case":id,"step":1,"status":"ok","events":[]})
    );
    reads
}
