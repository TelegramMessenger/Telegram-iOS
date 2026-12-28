use serde_json::{json, Value};

fn run(supplementary: bool, steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch(
        "linked-acct_account",
        &[json!({"supplementary":supplementary,"steps":inputs})],
    );
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn typing_update(user: i64) -> (Value, Value) {
    let update = [
        word(0x78d4dec1),
        word(0x2a17bf5c),
        word(0),
        long(user),
        word(0x16bf744e),
        word(2_000_000_000),
    ]
    .concat();
    done(json!({"op":"updates","bytes":update}))
}

fn set_typing(user: i64) -> Vec<u8> {
    [
        word(0x58943ee2),
        word(0),
        word(0xdde8a54c),
        long(user),
        long(user + 1000),
        word(0x16bf744e),
    ]
    .concat()
}

fn master(value: &str, keeps: bool) -> (Value, Value) {
    (json!({"op":"master","value":value}), json!(keeps))
}

#[test]
fn network_state_reports_online_as_updating_until_the_state_manager_catches_up() {
    let proxy = |address: &str, issues: bool| json!([address, issues]);
    run(
        true,
        vec![
            (
                json!({"op":"connection","count":8,"reached":[2,3,4,5,6,6,7,8],"values":[
                    ["connecting","p",true],
                    ["connecting"],
                    ["updating","p"],
                    ["updating"],
                    ["online","p"],
                    ["online","p"],
                    ["online"],
                    ["waiting"]
                ]}),
                json!([
                    ["waiting"],
                    ["connecting", proxy("p", true)],
                    ["connecting", null],
                    ["updating", proxy("p", false)],
                    ["updating", null],
                    ["updating", proxy("p", false)],
                    ["updating", null],
                    ["waiting"]
                ]),
            ),
            (json!({"op":"loggedOut"}), json!([false, true])),
        ],
    );
}

#[test]
fn a_master_account_keeps_its_connection_and_sends_local_typing() {
    let forwarded = super::reference_platform() == "ios";
    let online = |value: bool, expected: bool| {
        (
            json!({"op":"online","value":value,"forwarded":expected}),
            json!(expected),
        )
    };
    run(
        true,
        vec![
            done(json!({"op":"seed","user":501})),
            done(json!({"op":"seed","user":502})),
            master("always", true),
            done(json!({"op":"typing","user":501,"action":"add"})),
            (
                json!({"op":"requests","method":"messages.setTyping","count":1}),
                json!([set_typing(501)]),
            ),
            done(json!({"op":"typing","user":501,"action":"remove"})),
            done(json!({"op":"typing","user":502,"action":"acquire"})),
            (
                json!({"op":"requests","method":"messages.setTyping","count":2}),
                json!([set_typing(501), set_typing(502)]),
            ),
            done(json!({"op":"typing","user":502,"action":"release"})),
            master("never", false),
            master("now", true),
            online(true, forwarded),
            online(false, false),
        ],
    );
}

#[test]
fn incoming_typing_updates_are_listed_per_chat() {
    let empty_difference = [word(0x5d75a138), word(2), word(0)].concat();
    run(
        true,
        vec![
            done(json!({"op":"seed","user":500})),
            done(json!({"op":"authorize"})),
            done(json!({"op":"reply","method":"updates.getDifference","bytes":empty_difference})),
            done(json!({"op":"reset"})),
            (
                json!({"op":"requested","methods":["updates.getDifference"]}),
                json!(true),
            ),
            done(json!({"op":"caughtUp"})),
            typing_update(500),
            (
                json!({"op":"activities","user":500,"count":1}),
                json!({"peer":[[500,"typingText"]],"all":[[500,[[500,"typingText"]]]]}),
            ),
        ],
    );
}

#[test]
fn state_reset_cache_cleanup_and_preload_run_on_request() {
    run(
        true,
        vec![
            done(json!({"op":"seed","user":500})),
            done(json!({"op":"reset"})),
            (
                json!({"op":"requested","methods":["updates.getState"]}),
                json!(true),
            ),
            done(json!({"op":"resetCached"})),
            done(json!({"op":"preload","user":500})),
            (json!({"op":"cleanup","lowImpact":true}), json!(true)),
        ],
    );
}

#[test]
fn network_usage_counters_accumulate_per_category() {
    let zero = json!([0, 0, 0, 0]);
    run(
        true,
        vec![
            (json!({"op":"usage"}), json!([zero, zero, zero])),
            (
                json!({"op":"usage","delta":[1,2,3,4]}),
                json!([[1, 2, 3, 4], zero, zero]),
            ),
            (
                json!({"op":"usage","delta":[10,20,30,40]}),
                json!([[11, 22, 33, 44], zero, zero]),
            ),
        ],
    );
}

#[test]
fn account_setup_routes_resource_fetches_until_the_account_is_released() {
    let resource = |kind: &str, expect: bool| json!({"op":"resource","kind":kind,"expect":expect});
    let representation = |expect: bool| json!({"op":"representation","expect":expect});
    run(
        true,
        vec![
            (json!({"op":"setup"}), json!([false, false, false])),
            (resource("custom", true), json!(["size", 7])),
            (resource("unknown", false), json!("silent")),
            (representation(false), json!("silent")),
            (
                json!({"op":"setup","handlers":true}),
                json!([true, true, true]),
            ),
            (representation(true), json!("fixture-9")),
            (resource("cloud", true), json!(["dataPart"])),
            (
                json!({"op":"requested","methods":["upload.getFile"]}),
                json!(true),
            ),
            done(json!({"op":"release"})),
            (resource("custom", false), json!("silent")),
            (representation(false), json!("silent")),
        ],
    );
}

#[test]
fn a_main_app_account_starts_and_stops_without_the_server_answering() {
    run(
        false,
        vec![
            master("always", true),
            (
                json!({"op":"requested","methods":["help.getConfig"]}),
                json!(true),
            ),
            done(json!({"op":"reset"})),
            (
                json!({"op":"requested","methods":["updates.getState"]}),
                json!(true),
            ),
            master("never", false),
            done(json!({"op":"release"})),
        ],
    );
}

#[test]
fn only_records_without_a_logout_mark_keep_their_engine_alive() {
    run(
        true,
        vec![(
            json!({"op":"liveIds","records":[[3,false],[1,true],[2,false]]}),
            json!([2, 3]),
        )],
    );
}

#[test]
fn public_surfaces_report_idle_values_and_ignore_serialized_updates() {
    run(
        true,
        vec![
            (json!({"op":"feed"}), json!(true)),
            (json!({"op":"foreground"}), json!([false, null])),
            (json!({"op":"foreground","value":true}), json!([true, true])),
            (
                json!({"op":"foreground","value":false}),
                json!([false, false]),
            ),
            (json!({"op":"importantTasks"}), json!([0, 0, 0])),
            (
                json!({"op":"networkType","value":"wifi"}),
                json!(["wifi", "wifi"]),
            ),
            done(json!({"op":"addData","bytes":[1, 2, 3, 4]})),
        ],
    );
}

#[test]
fn stored_proxy_settings_are_applied_to_the_network_and_removed_again() {
    run(
        true,
        vec![
            (json!({"op":"appliedProxy","set":false}), Value::Null),
            done(json!({"op":"proxy","servers":[["127.0.0.1", 1080, "user", "pass"]]})),
            (
                json!({"op":"appliedProxy","set":true}),
                json!(["127.0.0.1", 1080, "user", "pass"]),
            ),
            done(json!({"op":"proxy","servers":[]})),
            (json!({"op":"appliedProxy","set":false}), Value::Null),
        ],
    );
}

#[test]
fn a_config_update_reloads_the_configuration_and_the_state_is_then_online() {
    let empty_difference = [word(0x5d75a138), word(2), word(0)].concat();
    let config_update = [word(0x78d4dec1), word(0xa229dd06), word(2_000_000_000)].concat();
    run(
        true,
        vec![
            (
                json!({"op":"requestCount","method":"help.getConfig","count":2}),
                json!(2),
            ),
            done(json!({"op":"authorize"})),
            done(json!({"op":"reply","method":"updates.getDifference","bytes":empty_difference})),
            done(json!({"op":"reset"})),
            (
                json!({"op":"requested","methods":["updates.getDifference"]}),
                json!(true),
            ),
            done(json!({"op":"caughtUp"})),
            (
                json!({"op":"connection","count":2,"reached":[2],"values":[["online"]]}),
                json!([["waiting"], ["online", null]]),
            ),
            (
                json!({"op":"requestCount","method":"help.getAppConfig","count":0}),
                json!(0),
            ),
            done(json!({"op":"updates","bytes":config_update})),
            (
                json!({"op":"requestCount","method":"help.getConfig","count":3}),
                json!(3),
            ),
            (
                json!({"op":"requestCount","method":"help.getAppConfig","count":1}),
                json!(1),
            ),
        ],
    );
}
