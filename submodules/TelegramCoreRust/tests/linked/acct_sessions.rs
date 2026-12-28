use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_sessions", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}
fn records(records: Value, current: Value, auth: Value) -> (Value, Value) {
    (
        json!({"op":"records"}),
        json!({"records":records,"current":current,"auth":auth}),
    )
}
fn set(records: Value, current: Value) -> (Value, Value) {
    done(json!({"op":"set","records":records,"current":current}))
}
fn list(path: &str, names: Value) -> (Value, Value) {
    (json!({"op":"list","path":path}), names)
}
fn requests(method: &str, count: u32) -> (Value, Value) {
    (json!({"op":"requests","method":method}), json!(count))
}
fn pause() -> (Value, Value) {
    done(json!({"op":"pause"}))
}

const FOREVER: i32 = 2_147_483_647;

fn unauthorized(id: i64, path: &str, dc: i32, testing: bool, timers: bool, state: &str) -> Value {
    json!({"kind":"unauthorized","id":id,"path":path,"dc":dc,"testing":testing,"keys":[],"timers":timers,"state":state})
}

#[allow(clippy::too_many_arguments)]
fn authorized(
    id: i64,
    peer: i64,
    dc: i32,
    testing: bool,
    support: bool,
    keys: Value,
    timers: bool,
    keychain: bool,
) -> Value {
    json!({
        "kind":"authorized","id":id,"peer":peer,"dc":dc,"testing":testing,"support":support,"supplementary":true,
        "path":format!("account-{id}"),"keys":keys,"timers":timers,"stored":{"peer":peer,"dc":dc,"keychain":keychain}
    })
}

#[test]
fn accounts_without_authorization_open_on_the_stored_or_initial_datacenter() {
    run(vec![
        (
            json!({"op":"open","name":"fresh","id":11}),
            unauthorized(11, "account-11", 1, false, true, "none"),
        ),
        (
            json!({"op":"open","name":"test","id":12,"testing":true}),
            unauthorized(12, "account-12", 1, true, true, "none"),
        ),
        done(json!({"op":"seed","id":13,"state":"unauthorized","dc":4,"testing":true})),
        (
            json!({"op":"open","name":"stored","id":13}),
            unauthorized(13, "account-13", 4, true, true, "UnauthorizedAccountState"),
        ),
        done(json!({"op":"seed","id":14,"config":["ios_killswitch_disable_request_timeout"]})),
        (
            json!({"op":"open","name":"slow","id":14}),
            unauthorized(14, "account-14", 1, false, false, "none"),
        ),
        (
            json!({"op":"open","name":"negative","id":-1}),
            unauthorized(-1, "account-18446744073709551615", 1, false, true, "none"),
        ),
    ]);
}

#[test]
fn backup_data_authorizes_only_an_account_that_has_no_state_yet() {
    let backup = json!({"dc":4,"peer":777,"key":17,"keyId":9000,"extra":[[2,22,34]]});
    let keys = json!([[2, 22, 256, 34, FOREVER], [4, 9000, 256, 17, FOREVER]]);
    run(vec![
        (
            json!({"op":"open","name":"restored","id":21,"testing":true,"backup":backup}),
            authorized(21, 777, 4, true, false, keys.clone(), true, true),
        ),
        done(json!({"op":"release","name":"restored"})),
        (
            json!({"op":"open","name":"again","id":21}),
            authorized(21, 777, 4, true, false, keys, true, true),
        ),
        done(json!({"op":"seed","id":22,"state":"unauthorized","dc":2,"testing":false})),
        (
            json!({"op":"open","name":"kept","id":22,"testing":true,"backup":backup}),
            unauthorized(22, "account-22", 2, false, true, "UnauthorizedAccountState"),
        ),
    ]);
}

#[test]
fn authorized_state_opens_an_account_and_an_unreadable_database_reports_upgrading() {
    run(vec![
        done(
            json!({"op":"seed","id":31,"state":"authorized","dc":2,"peer":42,"phone":"4211","testing":false,
            "config":["ios_killswitch_disable_request_timeout"]}),
        ),
        (
            json!({"op":"open","name":"support","id":31,"support":true,"testing":true}),
            authorized(31, 42, 2, false, true, json!([]), false, false),
        ),
        done(json!({"op":"seed","id":32,"state":"authorized","dc":2,"peer":43,"otherKey":true})),
        (
            json!({"op":"open","name":"wrong","id":32}),
            json!({"kind":"upgrading","progress":0}),
        ),
    ]);
}

#[test]
fn current_account_reloads_on_authorization_and_record_identity_changes_only() {
    let login = |testing: bool| json!({"kind":"unauthorized","dc":1,"testing":testing});
    let signed = |peer: i64, dc: i32, testing: bool, support: bool| json!({"kind":"authorized","new":true,"dc":dc,"peer":peer,"testing":testing,"support":support});
    run(vec![
        done(json!({"op":"current","name":"none","allocate":false})),
        (json!({"op":"log","name":"none","count":1}), json!([null])),
        done(json!({"op":"stop","name":"none"})),
        set(
            json!([{"id":41,"attributes":[["environment","test"],["support"]]}]),
            json!(41),
        ),
        done(json!({"op":"current","name":"main","allocate":true})),
        (
            json!({"op":"log","name":"main","count":1}),
            json!([login(true)]),
        ),
        done(
            json!({"op":"state","name":"main","state":"authorized","dc":2,"peer":500,"testing":true}),
        ),
        (
            json!({"op":"log","name":"main","count":2}),
            json!([login(true), signed(500, 2, true, true)]),
        ),
        set(
            json!([{"id":41,"attributes":[["sortOrder",3]]}]),
            json!(null),
        ),
        pause(),
        (
            json!({"op":"log","name":"main","count":2}),
            json!([login(true), signed(500, 2, true, true)]),
        ),
        set(
            json!([{"id":42,"attributes":[["environment","production"]]}]),
            json!(42),
        ),
        (
            json!({"op":"log","name":"main","count":3}),
            json!([login(true), signed(500, 2, true, true), login(false)]),
        ),
        done(json!({"op":"seed","id":43,"otherKey":true,"state":"authorized","dc":2,"peer":1})),
        set(json!([{"id":43,"attributes":[]}]), json!(43)),
        pause(),
        (
            json!({"op":"log","name":"main","count":3}),
            json!([login(true), signed(500, 2, true, true), login(false)]),
        ),
    ]);
}

#[test]
fn logout_marks_a_record_once_or_removes_it_when_the_server_already_logged_out() {
    let order = json!(["sortOrder", 1]);
    let out = json!(["loggedOut"]);
    let logout =
        |id: i64, remote: bool| (json!({"op":"logout","id":id,"remote":remote}), json!(true));
    run(vec![
        set(
            json!([{"id":51,"attributes":[order]},{"id":52,"attributes":[out]},{"id":53,"attributes":[]}]),
            json!(51),
        ),
        logout(51, false),
        logout(52, false),
        logout(404, false),
        logout(53, true),
        records(
            json!([[51, [order, out], null], [52, [out], null]]),
            json!(51),
            json!(null),
        ),
    ]);
}

#[test]
fn cleanup_logs_out_authorized_accounts_and_drops_stale_records_and_directories() {
    let out = json!(["loggedOut"]);
    let marked = json!([["loggedOut"], ["environment", "test"], ["support"]]);
    let authorized_seed = |id: i64| {
        done(json!({"op":"seed","id":id,"state":"authorized","dc":2,"peer":id,"testing":true}))
    };
    let mkdir = |path: &str| done(json!({"op":"mkdir","path":path}));
    let token_reply = json!([95, 131, 162, 195, 1, 0, 0, 0, 5, 116, 111, 107, 101, 110, 0, 0]);
    let log_out_bytes = json!([25, 186, 114, 62]);
    run(vec![
        mkdir("account-61"),
        mkdir("account-64"),
        mkdir("account-65"),
        mkdir("account-99"),
        mkdir("notes"),
        set(
            json!([
                {"id":61,"attributes":marked},
                {"id":64,"attributes":[],"session":"stale"},
                {"id":65,"attributes":[],"session":"current"}
            ]),
            json!(65),
        ),
        done(json!({"op":"reply","method":"auth.logOut","replies":[token_reply]})),
        done(json!({"op":"cleanup","name":"cleanup"})),
        done(json!({"op":"waitGone","paths":["root/account-64","root/account-99"]})),
        list("root", json!(["account-61", "account-65", "notes"])),
        requests("auth.logOut", 0),
        records(
            json!([[61, marked, null], [65, [], "current"]]),
            json!(65),
            json!(null),
        ),
        authorized_seed(62),
        set(json!([{"id":62,"attributes":[out]}]), json!(null)),
        done(json!({"op":"waitRecord","gone":62})),
        (
            json!({"op":"waitRequests","method":"auth.logOut","count":1}),
            json!([log_out_bytes]),
        ),
        (json!({"op":"tokens"}), json!([[116, 111, 107, 101, 110]])),
        done(json!({"op":"reply","method":"auth.logOut","replies":["AUTH_KEY_UNREGISTERED"]})),
        pause(),
        authorized_seed(63),
        set(json!([{"id":63,"attributes":[out]}]), json!(null)),
        done(json!({"op":"waitRecord","gone":63})),
        requests("auth.logOut", 2),
        (json!({"op":"tokens"}), json!([[116, 111, 107, 101, 110]])),
        records(
            json!([[61, marked, null], [65, [], "current"]]),
            json!(65),
            json!(null),
        ),
        done(json!({"op":"seed","id":67,"otherKey":true,"state":"authorized","dc":2,"peer":67})),
        set(json!([{"id":67,"attributes":[out]}]), json!(null)),
        pause(),
        requests("auth.logOut", 2),
        records(
            json!([[61, marked, null], [65, [], "current"], [67, [out], null]]),
            json!(65),
            json!(null),
        ),
    ]);
}

#[test]
fn cleanup_is_cancelled_when_the_logout_mark_disappears_and_restarts_when_it_returns() {
    let out = json!(["loggedOut"]);
    let logged_out = json!([95, 131, 162, 195, 0, 0, 0, 0]);
    run(vec![
        done(json!({"op":"seed","id":66,"state":"authorized","dc":2,"peer":66,"testing":true})),
        set(json!([{"id":66,"attributes":[out]}]), json!(null)),
        done(json!({"op":"cleanup","name":"cleanup"})),
        (
            json!({"op":"waitRequests","method":"auth.logOut","count":1}),
            json!([[25, 186, 114, 62]]),
        ),
        set(json!([{"id":66,"attributes":[]}]), json!(null)),
        pause(),
        records(json!([[66, [], null]]), json!(null), json!(null)),
        done(json!({"op":"reply","method":"auth.logOut","replies":[logged_out]})),
        set(json!([{"id":66,"attributes":[out]}]), json!(null)),
        done(json!({"op":"waitRecord","gone":66})),
        requests("auth.logOut", 2),
        (json!({"op":"tokens"}), json!([])),
    ]);
}

#[test]
fn unused_directories_are_those_without_a_live_record_or_the_current_auth() {
    let mkdir = |path: &str| done(json!({"op":"mkdir","path":path}));
    let remove = |suffix: &str| (json!({"op":"removeUnused","suffix":suffix}), json!(true));
    run(vec![
        done(json!({"op":"createAuth"})),
        set(
            json!([
                {"id":71,"attributes":[]},
                {"id":72,"attributes":[],"session":"current"},
                {"id":73,"attributes":[],"session":"stale"}
            ]),
            json!(null),
        ),
        mkdir("account-71"),
        mkdir("account-72"),
        mkdir("account-73"),
        mkdir("account-74"),
        done(json!({"op":"mkdir","auth":true})),
        mkdir("other-74"),
        done(json!({"op":"touch","path":"root/account-75"})),
        remove("/missing"),
        list(
            "root",
            json!([
                "account-71",
                "account-72",
                "account-73",
                "account-74",
                "account-75",
                "auth",
                "other-74"
            ]),
        ),
        remove(""),
        list(
            "root",
            json!(["account-71", "account-72", "auth", "other-74"]),
        ),
    ]);
}

#[test]
fn app_group_upgrade_removes_foreign_directories_and_excludes_data_from_backups() {
    let mkdir = |path: &str| done(json!({"op":"mkdir","path":path}));
    run(vec![
        mkdir("group/junk"),
        mkdir("group/old-data/nested"),
        mkdir("group/telegram-data"),
        mkdir("group/Library"),
        mkdir("group/.hidden"),
        done(json!({"op":"touch","path":"group/loose"})),
        (
            json!({"op":"upgrade","gone":["group/junk","group/old-data"]}),
            json!({"root":"group/telegram-data","excluded":true}),
        ),
        list(
            "group",
            json!([".hidden", "Library", "loose", "telegram-data"]),
        ),
    ]);
}

fn legacy(type_hash: i32, fields: &[u8]) -> Vec<u8> {
    let mut bytes = vec![1, b'_', 5];
    bytes.extend_from_slice(&type_hash.to_le_bytes());
    bytes.extend_from_slice(&(fields.len() as i32).to_le_bytes());
    bytes.extend_from_slice(fields);
    bytes
}

#[test]
fn record_attributes_decode_from_the_legacy_root_object_and_round_trip() {
    let decode =
        |bytes: Vec<u8>, value: Value| (json!({"op":"decodeAttribute","bytes":bytes}), value);
    let mut environment = vec![11];
    environment.extend_from_slice(b"environment");
    environment.extend_from_slice(&[0, 1, 0, 0, 0]);
    let mut order = vec![5];
    order.extend_from_slice(b"order");
    order.extend_from_slice(&[0, 7, 0, 0, 0]);
    run(vec![
        decode(legacy(-805_606_537, &[]), json!(["backup", null])),
        decode(
            legacy(796_680_841, &environment),
            json!(["environment", "test"]),
        ),
        decode(legacy(78_375_557, &order), json!(["sortOrder", 7])),
        decode(legacy(1_009_792_572, &[]), json!(["loggedOut"])),
    ]);
}

#[test]
fn changing_the_master_datacenter_rebuilds_the_login_network_only_when_it_differs() {
    let login = |dc: i32| unauthorized(81, "account-81", dc, false, true, "none");
    let changed = |same: bool, dc: i32, timers: bool| json!({"same":same,"account":unauthorized(81, "account-81", dc, false, timers, "none")});
    run(vec![
        (json!({"op":"open","name":"login","id":81}), login(1)),
        (
            json!({"op":"changeDc","name":"login","dc":1}),
            changed(true, 1, true),
        ),
        (
            json!({"op":"changeDc","name":"login","dc":4}),
            changed(false, 4, false),
        ),
        (
            json!({"op":"discovery","count":1}),
            json!(["dns.google.com"]),
        ),
    ]);
}

#[test]
fn record_attributes_encode_under_their_case_key_and_decode_back() {
    let attributes = json!([["support"], ["sortOrder", 7], ["backup"]]);
    let keyed = |key: &str, type_hash: i32, fields: &[u8]| {
        let mut bytes = vec![key.len() as u8];
        bytes.extend_from_slice(key.as_bytes());
        bytes.push(5);
        bytes.extend_from_slice(&type_hash.to_le_bytes());
        bytes.extend_from_slice(&(fields.len() as i32).to_le_bytes());
        bytes.extend_from_slice(fields);
        bytes
    };
    let mut order = vec![5];
    order.extend_from_slice(b"order");
    order.extend_from_slice(&[0, 7, 0, 0, 0]);
    let mut empty_data = vec![4];
    empty_data.extend_from_slice(b"data");
    empty_data.push(11);
    run(vec![(
        json!({"op":"roundTrip","attributes":attributes}),
        json!([
            {"bytes":keyed("supportUserInfo", -1_315_315_534, &[]),"value":["support"],"equal":true},
            {"bytes":keyed("sortOrder", 78_375_557, &order),"value":["sortOrder",7],"equal":true},
            {"bytes":keyed("backupData", -805_606_537, &empty_data),"value":["backup",null],"equal":true}
        ]),
    )]);
}

#[test]
fn app_group_upgrade_of_an_unusable_path_leaves_it_untouched() {
    run(vec![
        done(json!({"op":"touch","path":"group"})),
        done(json!({"op":"upgradeUnusable"})),
        list("", json!(["group", "metadata", "root"])),
    ]);
}

#[test]
fn a_standalone_manager_is_built_only_for_a_readable_authorized_database() {
    let manager = json!({"peer":77,"dc":4,"timers":false});
    run(vec![
        (json!({"op":"standalone","name":"empty","id":80}), Value::Null),
        done(json!({"op":"seed","id":81,"state":"unauthorized","dc":2})),
        (
            json!({"op":"standalone","name":"login","id":81}),
            Value::Null,
        ),
        done(json!({"op":"seed","id":82,"state":"authorized","dc":4,"peer":77,"phone":"7700"})),
        (
            json!({"op":"standalone","name":"stored","id":82}),
            manager.clone(),
        ),
        (
            json!({"op":"standaloneFetch","name":"stored","kind":"custom","expect":true}),
            json!("size 7"),
        ),
        (
            json!({"op":"standaloneFetch","name":"stored","kind":"unknown","expect":false}),
            json!("silent"),
        ),
        (
            json!({"op":"standaloneFetch","name":"stored","kind":"cloud","expect":true}),
            json!("dataPart"),
        ),
        (
            json!({"op":"standalone","name":"core","id":82,"variant":1}),
            manager,
        ),
        done(
            json!({"op":"seed","id":83,"state":"authorized","dc":2,"peer":78,"otherKey":true}),
        ),
        (
            json!({"op":"standalone","name":"locked","id":83}),
            Value::Null,
        ),
    ]);
}

#[test]
fn only_the_newest_keychain_of_an_account_reads_and_writes_its_entries() {
    let keychain = |action: &str, value: i64| {
        json!({"op":"keychain","name":"first","action":action,"value":value})
    };
    run(vec![
        done(json!({"op":"seed","id":84,"state":"authorized","dc":2,"peer":79})),
        (
            json!({"op":"open","name":"first","id":84}),
            authorized(84, 79, 2, false, false, json!([]), true, false),
        ),
        (keychain("set", 5), json!([5, true])),
        (keychain("remove", 0), json!([null, false])),
        (keychain("set", 6), json!([6, true])),
        (
            json!({"op":"standalone","name":"second","id":84}),
            json!({"peer":79,"dc":2,"timers":false}),
        ),
        (keychain("get", 0), json!([null, true])),
        (keychain("set", 7), json!([null, true])),
        (keychain("remove", 0), json!([null, true])),
    ]);
}
