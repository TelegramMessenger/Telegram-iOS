use serde_json::{json, Value};
use std::{env, fs, path::PathBuf, process::Command};

fn observe(name: &str, input: Value) -> Value {
    let root = PathBuf::from(env::var_os("STATE_OBSERVATIONS").unwrap());
    let directory = root.join(name);
    fs::create_dir(&directory).unwrap();
    for child in ["Documents", "Library/Caches", "tmp"] {
        fs::create_dir_all(directory.join(child)).unwrap();
    }
    fs::write(
        directory.join("input.json"),
        serde_json::to_vec(&input).unwrap(),
    )
    .unwrap();
    let result = Command::new(env::var_os("STATE_XCTEST").unwrap())
        .args(["-XCTest", "StateProbe.StateObservations/testSchedule"])
        .arg(root.join("StateProbe.xctest"))
        .current_dir(&directory)
        .env("TELEGRAM_CORE_TEST_HOME", &directory)
        .env("HOME", &directory)
        .env("CFFIXED_USER_HOME", &directory)
        .env("TMPDIR", directory.join("tmp"))
        .env("TMP", directory.join("tmp"))
        .env("TEMP", directory.join("tmp"))
        .env("LLVM_PROFILE_FILE", directory.join("profile.profraw"))
        .output()
        .unwrap();
    fs::write(
        directory.join("xctest.log"),
        [result.stdout, result.stderr].concat(),
    )
    .unwrap();
    assert!(result.status.success(), "{name}");
    serde_json::from_slice(&fs::read(directory.join("observed.json")).unwrap()).unwrap()
}

fn missing(name: &str, tag: u16) {
    let trace = observe(
        name,
        json!({"tag":tag,"id":42,"timestamp":100,"sibling":43,"siblingTimestamp":i32::MAX}),
    );
    assert_eq!(
        trace,
        json!([false, [tag, 42, 100], [tag, 43, i32::MAX], false])
    );
}

#[test]
fn missing_message_on_delete_clears_only_the_due_timer() {
    missing("delete", 0);
}

#[test]
fn missing_message_on_media_clear_keeps_the_next_timer() {
    missing("clear", 1);
}

#[test]
fn applied_state_before_reporter_inputs_neither_sends_nor_starts_a_report() {
    let trace = observe(
        "reporter",
        json!({"actions":["apply","foreground","foreground","apply"]}),
    );
    assert_eq!(
        trace,
        json!([[false, 0], [false, 0], [false, 0], [false, 0]])
    );
}
