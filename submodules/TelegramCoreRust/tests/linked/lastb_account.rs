use serde_json::{json, Value};

fn run(steps: Vec<(Value, Option<Value>)>) {
    super::require_linked_backend();
    let actions: Vec<&Value> = steps.iter().map(|(action, _)| action).collect();
    let input = json!({ "actions": actions });
    let output = crate::common::batch("linked-lastb_account", &[input]).remove(0);
    let observed = output.as_array().unwrap();
    let expected: Vec<(&Value, &Value)> = steps
        .iter()
        .filter_map(|(action, value)| value.as_ref().map(|value| (action, value)))
        .collect();
    for (index, (action, value)) in expected.iter().enumerate() {
        assert_eq!(&observed[index], *value, "step {action}");
    }
    assert_eq!(observed.len(), expected.len());
}

fn act(action: Value) -> (Value, Option<Value>) {
    (action, None)
}

fn see(action: Value, expected: Value) -> (Value, Option<Value>) {
    (action, Some(expected))
}

#[test]
fn a_database_written_by_the_legacy_tables_is_migrated_with_its_current_and_auth_records() {
    let first = json!([1, []]);
    let auth = json!([9, []]);
    run(vec![
        see(
            json!([
                "tables",
                [
                    ["record", 1, []],
                    ["record", 2, []],
                    ["read", 2],
                    ["record", 2, null],
                    ["foreign", 3],
                    ["read", 1],
                    ["read", 2],
                    ["read", 3],
                    ["current", 1],
                    ["auth", 7, []],
                    ["auth", null],
                    ["readAuth"],
                    ["auth", 9, []],
                    ["readAuth"]
                ]
            ]),
            json!([
                [2, []],
                first,
                null,
                null,
                null,
                auth,
                [[1, true], [2, true], [2, false]],
                [["current", 1], ["auth", 7], ["auth", null], ["auth", 9]]
            ]),
        ),
        act(json!(["open"])),
        see(json!(["state"]), json!([[first], first, auth])),
        see(json!(["stored"]), json!([first])),
    ]);
}

#[test]
fn deprecated_resource_paths_follow_the_stored_file() {
    run(vec![
        act(json!(["open"])),
        see(
            json!(["resources", 5]),
            json!([
                [null, null],
                "telegram-local-file-5",
                "telegram-local-file-5",
                "telegram-local-file-5.mp4",
                [4, 5, 6],
                "telegram-local-file-5.bin"
            ]),
        ),
        see(
            json!(["attempts", 3, 100, 200]),
            json!([3, 100, 200, true, false]),
        ),
    ]);
}

#[test]
fn the_current_record_is_reported_again_only_when_it_changes() {
    let current = json!([1, [["sortOrder", 1], ["loggedOut"]]]);
    let changed = json!([1, [["sortOrder", 2], ["loggedOut"]]]);
    run(vec![
        act(json!(["open"])),
        act(json!(["set", 1, [["sortOrder", 1], ["loggedOut"]]])),
        act(json!(["current", 1])),
        act(json!(["watchCurrent"])),
        see(json!(["log", 1]), json!([current])),
        act(json!(["set", 2, []])),
        act(json!(["set", 1, [["sortOrder", 2], ["loggedOut"]]])),
        see(json!(["log", 2]), json!([current, changed])),
    ]);
}

#[test]
fn a_temporary_account_record_is_allocated_for_this_session_and_completes() {
    run(vec![
        act(json!(["open"])),
        see(
            json!(["temporary"]),
            json!([["id", "completed"], [[0, true]]]),
        ),
    ]);
}

#[test]
fn sealing_login_keys_rewrites_only_the_backup_copies_of_a_record() {
    run(vec![
        act(json!(["open"])),
        act(json!(["set", 1, [["loggedOut"], ["backup"]]])),
        see(json!(["seal", true]), json!([1, 0, false])),
        see(
            json!(["stored"]),
            json!([[1, [["loggedOut"], ["backup", "sealed"]]]]),
        ),
        see(json!(["seal", false]), json!([1, 0, false])),
        see(
            json!(["stored"]),
            json!([[1, [["loggedOut"], ["backup", "plain"]]]]),
        ),
    ]);
}

#[test]
fn a_released_manager_does_not_retry_its_failed_state_write() {
    run(vec![
        act(json!(["open"])),
        act(json!(["set", 1, []])),
        see(json!(["stored"]), json!([[1, []]])),
        see(json!(["releasedWrite", 2]), json!([[1, []]])),
    ]);
}
