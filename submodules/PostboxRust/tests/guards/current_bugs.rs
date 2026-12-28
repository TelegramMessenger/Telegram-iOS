use super::*;
use serde_json::{json, Value};

#[test]
#[ignore = "requires the Swift Debug probe"]
fn vacuum_traps_after_size_on_the_same_handle() {
    check_swift_diagnostic(
        "CURBUG-VACUUM",
        &[
            (json!(["queries", "source", ["vacuum"]]), Some(json!([]))),
            (json!(["queries", "source", ["size"], ["vacuum"]]), None),
        ],
        2,
        "Postbox/SqliteValueBox.swift:2667: Precondition failed",
    );
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn pinned_folder_archive_move_completes_or_traps_on_the_duplicate_index() {
    check_swift_diagnostic(
        "CURBUG-ARCHIVE-PIN",
        &[
            (
                json!([
                    "pages", "tx", ["seed", 11, 1, 100, 0],
                    ["seed", 12, 1, 200, 0], ["seed", 13, 1, 300, 0]
                ]),
                Some(json!([])),
            ),
            (
                json!(["replaychats", "watch", "rows", [11, 12], [13]]),
                Some(json!([[[12, 1, 1], [11, 0, 1]]])),
            ),
            (
                json!([
                    "chats", "tx", ["message", 11, 2, 400, "new"], ["include", 12, 1, null]
                ]),
                Some(json!([])),
            ),
            (
                json!(["replaychats", "drain"]),
                Some(json!([[[12, 1, 1], [11, 0, 2]]])),
            ),
            (
                json!(["chats", "tx", ["index", 12]]),
                Some(json!([[1, 12, 1, 200, -1]])),
            ),
            (json!(["chats", "tx", ["exclude", 11]]), Some(json!([]))),
            (json!(["replaychats", "drain"]), Some(json!([[[12, 1, 1]]]))),
            (
                json!([
                    "chats", "tx", ["include", 11, 0, null], ["message", 12, 2, 500, "other"]
                ]),
                Some(json!([])),
            ),
            (
                json!(["replaychats", "stop"]),
                Some(json!([[[12, 1, 2], [11, 0, 2]]])),
            ),
        ],
        3,
        "Postbox/ChatListViewState.swift:1130: Fatal error: Inserting an existing index is not allowed",
    );
}

fn check_swift_diagnostic(
    case: &str,
    steps: &[(Value, Option<Value>)],
    trap_step: usize,
    diagnostic: &str,
) {
    let root = tempfile::tempdir().unwrap();
    let db = root.path().join("db");
    fs::create_dir(&db).unwrap();
    let input = root.path().join("requests");
    let output = root.path().join("replies");
    let error = root.path().join("error");
    let mut requests = String::new();
    for (index, (op, _)) in steps.iter().enumerate() {
        let request = json!({"version": 1, "case": case, "step": index + 1, "op": op});
        requests.push_str(&format!("{request}\n"));
    }
    fs::write(&input, requests).unwrap();

    let swift = env::var("POSTBOX_SWIFT")
        .unwrap_or_else(|_| ".build/postbox-conformance/swift/debug/PostboxProbe".into());
    let profiles = env::var_os("POSTBOX_PROFILES").map(std::path::PathBuf::from);
    let profile = profiles.as_ref().map_or_else(
        || "/dev/null".into(),
        |folder| folder.join("%p-%m%c.profraw"),
    );
    let mut child = Command::new(swift)
        .arg(db)
        .arg("create")
        .env("SWIFT_BACKTRACE", "enable=no")
        .env("LLVM_PROFILE_FILE", profile)
        .stdin(fs::File::open(input).unwrap())
        .stdout(fs::File::create(&output).unwrap())
        .stderr(fs::File::create(&error).unwrap())
        .spawn()
        .unwrap();
    let status = child
        .wait_timeout(Duration::from_secs(35))
        .unwrap()
        .unwrap_or_else(|| {
            let _ = child.kill();
            let _ = child.wait();
            panic!("{case}: Swift probe timed out");
        });
    let errors = fs::read_to_string(error).unwrap();
    let (completed, marker) = if status.success() {
        (
            steps.len(),
            "Postbox/ChatListViewState.swift: completed archive move",
        )
    } else {
        assert!(
            status.code().is_none(),
            "{case}: unexpected exit {status}: {errors}"
        );
        assert!(
            errors.lines().any(|line| line == diagnostic),
            "{case}: expected {diagnostic}, received {errors}"
        );
        (trap_step - 1, diagnostic)
    };
    let wanted: Vec<_> = steps[..completed]
        .iter()
        .enumerate()
        .map(|(index, (_, reads))| {
            let step = index + 1;
            let reads = reads
                .as_ref()
                .unwrap_or_else(|| panic!("{case}/{step}: expected {diagnostic}"));
            json!({"version": 1, "case": case, "step": step, "status": "ok", "reads": reads, "events": []})
        })
        .collect();
    let observed: Vec<Value> = fs::read_to_string(output)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(wanted, observed, "{case}");
    if let Some(folder) = profiles {
        fs::write(folder.join(format!("{}.completed", child.id())), marker).unwrap();
    }
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn raw_object_standard_encoder_is_unsupported() {
    check_swift_diagnostic(
        "REV-RAW-ENC",
        &[(json!(["misc", "rawCodable", true, "ff00", 17]), None)],
        1,
        "Postbox/AdaptedPostboxEncoder.swift:15: Fatal error",
    );
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn raw_object_standard_decoder_is_unsupported() {
    check_swift_diagnostic(
        "REV-RAW-DEC",
        &[(json!(["misc", "rawCodable", false, "7b7d", 17]), None)],
        1,
        "Postbox/AdaptedPostboxDecoder.swift:24: Fatal error",
    );
}
