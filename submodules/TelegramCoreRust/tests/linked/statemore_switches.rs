use serde_json::{json, Value};

const INDEX_KEY: &str = "ios_killswitch_disable_proved_history_index";
const WRITES_KEY: &str = "ios_killswitch_disable_proved_history_writes";

fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_switches", &[json!({ "steps": steps })]).remove(0)
        ["trace"]
        .take()
}
fn record(id: i64, logged_out: bool) -> Value {
    json!({"op":"record","id":id,"loggedOut":logged_out})
}
fn confirm(which: &str, account: i64, keys: &[&str]) -> Value {
    let data: serde_json::Map<String, Value> =
        keys.iter().map(|key| (key.to_string(), json!(0))).collect();
    json!({"op":"confirm","which":which,"account":account,"data":data})
}
fn stored() -> Value {
    json!({"op":"stored"})
}

#[test]
fn defaults_choose_the_proved_paths_and_older_values_decode_as_unset() {
    let out = run(vec![
        json!({"op":"defaults"}),
        json!({"op":"decodeEmpty"}),
        stored(),
        json!({"op":"storedWith"}),
    ]);
    assert_eq!(
        out,
        json!([
            [false, false, null, "lean", "lean", INDEX_KEY, WRITES_KEY],
            [false, false, null, [[], false]],
            ["lean", "lean"],
            ["swift", "checked"]
        ])
    );
}

#[test]
fn the_debug_override_of_each_switch_chooses_swift_on_its_own() {
    let out = run(vec![
        json!({"op":"override","which":"index","forces":true}),
        stored(),
        json!({"op":"override","which":"index","forces":false}),
        json!({"op":"override","which":"writes","forces":true}),
        stored(),
        json!({"op":"override","which":"writes","forces":false}),
        stored(),
    ]);
    assert_eq!(
        out,
        json!([
            true,
            ["swift", "lean"],
            false,
            true,
            ["lean", "swift"],
            false,
            ["lean", "lean"]
        ])
    );
}

#[test]
fn any_server_value_latches_the_killswitch_across_live_accounts() {
    let out = run(vec![
        record(1, false),
        record(2, false),
        json!({"op":"confirm","which":"index","account":1,"data":null}),
        stored(),
        confirm("index", 2, &[INDEX_KEY]),
        stored(),
        confirm("index", 1, &["other"]),
        stored(),
        confirm("index", 3, &[]),
        confirm("index", 2, &["other"]),
        stored(),
        confirm("writes", 1, &[WRITES_KEY]),
        confirm("writes", 1, &[WRITES_KEY]),
        stored(),
    ]);
    assert_eq!(
        out,
        json!([
            [[[1, false]], false],
            ["lean", "lean"],
            [[[1, false], [2, true]], true],
            ["swift", "lean"],
            [[[2, true], [1, false]], true],
            ["swift", "lean"],
            [[[2, true], [1, false]], true],
            [[[1, false], [2, false]], false],
            ["lean", "lean"],
            [[[1, true]], true],
            [[[1, true]], true],
            ["lean", "swift"]
        ])
    );
}

#[test]
fn a_logged_out_account_counts_until_a_live_one_has_its_own_word() {
    let out = run(vec![
        record(1, false),
        confirm("index", 1, &[INDEX_KEY]),
        confirm("writes", 1, &[WRITES_KEY]),
        record(1, true),
        record(2, false),
        stored(),
        confirm("index", 1, &[INDEX_KEY]),
        confirm("index", 2, &[]),
        stored(),
    ]);
    assert_eq!(
        out,
        json!([
            [[[1, true]], true],
            [[[1, true]], true],
            ["swift", "swift"],
            [[[1, true]], true],
            [[[2, false]], false],
            ["lean", "swift"]
        ])
    );
}

#[test]
fn a_test_environment_wins_and_the_first_opening_account_fixes_the_writes() {
    let out = run(vec![
        json!({"op":"toRun","read":"lean","environment":{}}),
        json!({"op":"toRun","read":"lean","environment":{"PROVED_HISTORY_WRITES":"swift"}}),
        json!({"op":"toRun","read":"swift","environment":{"PROVED_HISTORY_WRITES":"lean"}}),
        json!({"op":"toRun","read":"swift","environment":{"PROVED_HISTORY_WRITES":"checked"}}),
        json!({"op":"toRun","read":"checked","environment":{"PROVED_HISTORY_WRITES":"yes"}}),
        json!({"op":"adopt","read":"checked"}),
        json!({"op":"adopt","read":"swift"}),
        json!({"op":"adopt","read":"lean"}),
    ]);
    assert_eq!(
        out,
        json!(["lean", "swift", "lean", "checked", "checked", "checked", "checked", "checked"])
    );
}

#[test]
fn the_difference_limit_override_is_kept_in_account_preferences() {
    let out = run(vec![
        json!({"op":"debug","limit":10}),
        json!({"op":"debug","limit":0}),
        json!({"op":"debug","limit":null}),
    ]);
    assert_eq!(out, json!([10, 0, "none"]));
}
