use super::*;
use serde_json::{json, Value};

#[test]
#[ignore = "requires the Swift Debug probe"]
fn vacuum_succeeds_after_size_on_the_same_handle() {
    check_swift_steps(
        "CURBUG-VACUUM",
        &[
            (json!(["queries", "source", ["vacuum"]]), Reads(json!([]))),
            (
                json!(["queries", "source", ["size"], ["vacuum"], ["size"]]),
                Sizes,
            ),
        ],
    );
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn pinned_folder_archive_move_completes_without_duplicates() {
    check_swift_steps(
        "CURBUG-ARCHIVE-PIN",
        &[
            (
                json!([
                    "pages",
                    "tx",
                    ["seed", 11, 1, 100, 0],
                    ["seed", 12, 1, 200, 0],
                    ["seed", 13, 1, 300, 0]
                ]),
                Reads(json!([])),
            ),
            (
                json!(["replaychats", "watch", "rows", [11, 12], [13]]),
                Reads(json!([[[12, 1, 1], [11, 0, 1]]])),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["message", 11, 2, 400, "new"],
                    ["include", 12, 1, null]
                ]),
                Reads(json!([])),
            ),
            (
                json!(["replaychats", "drain"]),
                Reads(json!([[[12, 1, 1], [11, 0, 2]]])),
            ),
            (
                json!(["chats", "tx", ["index", 12]]),
                Reads(json!([[1, 12, 1, 200, -1]])),
            ),
            (json!(["chats", "tx", ["exclude", 11]]), Reads(json!([]))),
            (
                json!(["replaychats", "drain"]),
                Reads(json!([[[12, 1, 1]]])),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 11, 0, null],
                    ["message", 12, 2, 500, "other"]
                ]),
                Reads(json!([])),
            ),
            (
                json!(["replaychats", "stop"]),
                Reads(json!([[[12, 1, 2], [11, 0, 2]]])),
            ),
        ],
    );
}

enum Outcome {
    Reads(Value),
    Sizes,
    Trap(&'static str),
}
use Outcome::*;

fn check_swift_steps(case: &str, steps: &[(Value, Outcome)]) {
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
    let observed: Vec<Value> = fs::read_to_string(output)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    let (completed, marker) = match steps.last().unwrap().1 {
        Trap(diagnostic) => {
            assert!(
                status.code().is_none(),
                "{case}: unexpected exit {status}: {errors}"
            );
            assert!(
                errors.lines().any(|line| line == diagnostic),
                "{case}: expected {diagnostic}, received {errors}"
            );
            (steps.len() - 1, diagnostic)
        }
        _ => {
            assert!(status.success(), "{case}: {status}: {errors}");
            (steps.len(), "Postbox/Successful replay")
        }
    };
    assert_eq!(observed.len(), completed, "{case}");
    for (index, reply) in observed.iter().enumerate() {
        let reads = match &steps[index].1 {
            Reads(value) => value.clone(),
            Sizes => {
                let before = reply["reads"][0].as_u64().unwrap();
                let after = reply["reads"][1].as_u64().unwrap();
                assert!(before > 0 && after > 0);
                json!([before, after])
            }
            Trap(_) => panic!("unexpected reply for trap"),
        };
        assert_eq!(
            *reply,
            json!({"version": 1, "case": case, "step": index+1, "status": "ok", "reads": reads, "events": []}),
            "{case}"
        );
    }
    if let Some(folder) = profiles {
        fs::write(folder.join(format!("{}.completed", child.id())), marker).unwrap();
    }
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn raw_object_standard_encoder_is_unsupported() {
    check_swift_steps(
        "REV-RAW-ENC",
        &[(
            json!(["misc", "rawCodable", true, "ff00", 17]),
            Trap("Postbox/AdaptedPostboxEncoder.swift:15: Fatal error"),
        )],
    );
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn raw_object_standard_decoder_is_unsupported() {
    check_swift_steps(
        "REV-RAW-DEC",
        &[(
            json!(["misc", "rawCodable", false, "7b7d", 17]),
            Trap("Postbox/AdaptedPostboxDecoder.swift:24: Fatal error"),
        )],
    );
}

#[test]
#[ignore = "requires the Swift Debug probe"]
fn clearing_notice_cache_with_pending_keys_is_rejected() {
    check_swift_steps(
        "REV-NOTICE-PENDING",
        &[
            (
                json!([
                    "misc",
                    "noticeCache",
                    905,
                    "0102",
                    "03",
                    "cafe",
                    "beef",
                    true
                ]),
                Reads(json!([
                    905, false, 0, 4096, true, 905, 0, true, "cafe", "beef"
                ])),
            ),
            (
                json!([
                    "misc",
                    "noticeCache",
                    905,
                    "0102",
                    "03",
                    "cafe",
                    "beef",
                    false
                ]),
                Trap("Postbox/NoticeTable.swift:88: Assertion failed"),
            ),
        ],
    );
}
