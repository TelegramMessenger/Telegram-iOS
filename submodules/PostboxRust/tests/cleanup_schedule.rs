use serde_json::{json, Value};
use std::{
    env, fs,
    io::Write,
    process::{Command, Stdio},
    time::Duration,
};
use wait_timeout::ChildExt;

fn schedule(hold: Option<&str>) {
    let dir = tempfile::tempdir().unwrap();
    let reply = dir.path().join("reply");
    let db = dir.path().join("db");
    fs::create_dir(&db).unwrap();
    let mut op = vec!["p2mediab", "cleanup_release_cancel"];
    op.extend(hold);
    let request = json!({"version":1, "case":"P2MB44", "step":1, "op":op});
    let mut child = Command::new(env::var_os("POSTBOX_SWIFT").expect("set POSTBOX_SWIFT"))
        .arg(db)
        .arg("create")
        .env("LLVM_PROFILE_FILE", "/dev/null")
        .env("POSTBOX_PROBE_STRICT_TRANSACTIONS", "1")
        .stdin(Stdio::piped())
        .stdout(fs::File::create(&reply).unwrap())
        .spawn()
        .unwrap();
    writeln!(child.stdin.take().unwrap(), "{request}").unwrap();
    let Some(status) = child.wait_timeout(Duration::from_secs(35)).unwrap() else {
        child.kill().unwrap();
        child.wait().unwrap();
        panic!("cleanup schedule {hold:?} timed out");
    };
    assert!(status.success(), "{hold:?} {status}");
    let mut response: Value = serde_json::from_slice(&fs::read(reply).unwrap()).unwrap();
    let reads = response["reads"].take();
    assert_eq!(
        response,
        json!({"case":"P2MB44","step":1,"version":1,"events":[],"reads":null,"status":"ok"})
    );
    assert_eq!(reads[0], 1);
    assert_eq!(reads[1], true);
    let lines: Vec<_> = reads[2]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| s.as_str().unwrap())
        .collect();
    let find = |needle: &str| {
        let indices: Vec<_> = lines
            .iter()
            .enumerate()
            .filter_map(|(i, s)| {
                (s.contains(needle)
                    && (!needle.starts_with('/') || s.contains(" opening sqlite at ")))
                .then_some(i)
            })
            .collect();
        assert_eq!(indices.len(), 1, "{needle} {lines:?}");
        indices[0]
    };
    assert_eq!(
        lines.iter().filter(|s| **s == "Did commit final").count(),
        3
    );
    let primary = find("/storage/db/db_sqlite");
    let cache = find("/cache-storage/db/db_sqlite");
    let start = find("TimeBasedCleanup: reset scan id: ");
    let id = lines[start]
        .split("reset scan id: ")
        .last()
        .unwrap()
        .parse::<u32>()
        .unwrap();
    let finish = find(&format!(
        "TimeBasedCleanup: scan id: {id} finished (cancelled)"
    ));
    assert!(primary < cache && start < finish, "{lines:?}");
    assert!(
        !lines
            .iter()
            .any(|s| s.contains(" failed: ") || s.contains("SQL error")),
        "{lines:?}"
    );
    if let Some(target) = hold {
        assert_eq!(reads.as_array().unwrap().len(), 4);
        assert_eq!(reads[3], json!([0, 0]));
        let resume = find("storage resumed");
        assert!(finish < resume);
        match target {
            "storage" => assert!(primary < start && resume < cache),
            "cache-storage" => assert!(cache < start),
            _ => unreachable!(),
        }
    } else {
        assert_eq!(reads.as_array().unwrap().len(), 3);
        assert!(cache < start);
        assert!(!lines.contains(&"storage resumed"));
    }
}

#[test]
fn release_after_both_stores_report_size() {
    schedule(None)
}
#[test]
fn release_before_storage_open() {
    schedule(Some("storage"))
}
#[test]
fn release_before_cache_open() {
    schedule(Some("cache-storage"))
}
