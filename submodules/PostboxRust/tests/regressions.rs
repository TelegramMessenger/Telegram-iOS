use serde_json::{json, Value};
use std::fs;
use std::process::Command;
use std::time::Duration;
use wait_timeout::ChildExt;

fn reproduce(case: &str, operations: &[Value]) -> Vec<Value> {
    let mut payload = String::new();
    for (index, operation) in operations.iter().enumerate() {
        let request = json!({"version":1, "case":case, "step":index+1, "op":operation});
        payload.push_str(&format!("{request}\n"));
    }
    let root = tempfile::tempdir().unwrap();
    let folder = root.path();
    let db = folder.join("db");
    fs::create_dir(&db).unwrap();
    let input = folder.join("request");
    let output = folder.join("reply");
    fs::write(&input, payload).unwrap();
    let mut child = Command::new(std::env::var("POSTBOX_SWIFT").unwrap())
        .arg(db)
        .arg("create")
        .env("LLVM_PROFILE_FILE", folder.join("discard.profraw"))
        .stdin(fs::File::open(input).unwrap())
        .stdout(fs::File::create(&output).unwrap())
        .spawn()
        .unwrap();
    let status = child
        .wait_timeout(Duration::from_secs(35))
        .unwrap()
        .unwrap_or_else(|| {
            let _ = child.kill();
            let _ = child.wait();
            panic!("regression timed out")
        });
    assert!(status.success(), "unexpected adapter exit {status}");
    let replies: Vec<Value> = fs::read_to_string(output)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(operations.len(), replies.len());
    for (index, reply) in replies.iter().enumerate() {
        assert_eq!(reply["status"], "ok");
        assert_eq!(reply["events"], json!([]));
        assert_eq!(reply["case"], case);
        assert_eq!(reply["step"], index + 1);
        assert_eq!(reply["version"], 1);
    }
    replies
        .into_iter()
        .map(|mut reply| reply["reads"].take())
        .collect()
}

#[test]
fn album_should_rejoin_after_separator_is_deleted() {
    let reads = reproduce(
        "HB06",
        &[json!(["holdback","groups",{"at":2},
            [["put",[1,3],{"group":77}]], [["put",[2],{}]], [["delete",[2]]]
        ])],
    );
    let joined = json!([[1, [1, 3]], [3, [1, 3]]]);
    let split = json!([[1, [1]], [2, []], [3, [3]]]);
    assert_eq!(
        reads[0],
        json!([
            [["Initial", joined]],
            [["Generic", split]],
            [["Generic", joined]]
        ])
    );
}

#[test]
fn pinned_folder_should_survive_archive_move() {
    for _ in 0..12 {
        let reads = reproduce(
            "replay-pins",
            &[
                json!([
                    "pages",
                    "tx",
                    ["seed", 11, 1, 100, 0],
                    ["seed", 12, 1, 200, 0],
                    ["seed", 13, 1, 300, 0]
                ]),
                json!(["replaychats", "watch", "rows", [11, 12], [13]]),
                json!([
                    "chats",
                    "tx",
                    ["message", 11, 2, 400, "new"],
                    ["include", 12, 1, null]
                ]),
                json!(["replaychats", "drain"]),
                json!(["chats", "tx", ["exclude", 11]]),
                json!(["replaychats", "drain"]),
                json!([
                    "chats",
                    "tx",
                    ["include", 11, 0, null],
                    ["message", 12, 2, 500, "other"]
                ]),
                json!(["replaychats", "stop"]),
            ],
        );
        for step in [0, 2, 4, 6] {
            assert_eq!(reads[step], json!([]));
        }
        assert_eq!(reads[1], json!([[[12, 1, 1], [11, 0, 1]]]));
        assert_eq!(reads[3], json!([[[12, 1, 1], [11, 0, 2]]]));
        assert_eq!(reads[5], json!([[[12, 1, 1]]]));
        assert_eq!(reads[7], json!([[[12, 1, 2], [11, 0, 2]]]));
    }
}

#[test]
fn vacuum_should_succeed_after_size_query() {
    let reads = reproduce(
        "vacuum-after-size",
        &[json!(["queries", "source", ["size"], ["vacuum"]])],
    );
    assert_eq!(reads[0].as_array().unwrap().len(), 1);
    assert!(reads[0][0].as_u64().unwrap() > 0);
}

#[test]
fn unequal_namespaces_must_not_each_precede_the_other() {
    let reads = reproduce(
        "namespace-order",
        &[json!([
            "taggaps",
            [
                "compare-invalidations",
                [17, 0, null, 2, null],
                [17, 1, null, 2, null]
            ]
        ])],
    );
    let pair = &reads[0][0];
    let forward = pair[0].as_bool().unwrap();
    let reverse = pair[1].as_bool().unwrap();
    assert_ne!(
        forward, reverse,
        "expected a strict ordering for unequal namespaces"
    );
}

#[test]
fn descriptor_scan_should_finish_and_exclude_closed_files() {
    let reads = reproduce(
        "descriptor lifetime",
        &[json!(["medialast", "descriptors", "13579bdf2468ace0"])],
    );
    assert_eq!(reads, vec![json!([true, false])]);
}

fn check_fresh_chat(id: &str, steps: Vec<(Value, Value)>) {
    let (operations, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    assert_eq!(reproduce(id, &operations), expected);
}

#[test]
fn fresh_chat_list_retains_earlier_failure_until_failed_row_is_removed() {
    check_fresh_chat(
        "FRESH-FAILURE",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "sender", false, null],
                    ["peer", 2, "other", false, null],
                    ["message", 1, null],
                    ["message", 2, null],
                    ["include", 1],
                    ["include", 2]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["failed", 1]]),
                json!([[10, false]]),
            ),
            (
                json!([
                    "chataudit",
                    ["fresh-status", 1],
                    ["fresh-status", 2],
                    ["later", 1]
                ]),
                json!([[11, true], [10, false]]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["remove-failure", 1]]),
                json!([[12, true]]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["fresh-status", 2]]),
                json!([[12, false], [10, false]]),
            ),
        ],
    );
}
