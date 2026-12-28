use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_manager", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}
fn open() -> (Value, Value) {
    done(json!({"op":"open"}))
}
fn close() -> (Value, Value) {
    done(json!({"op":"close"}))
}
fn tx(ops: Vec<(Value, Value)>) -> (Value, Value) {
    let (inputs, outputs): (Vec<_>, Vec<_>) = ops.into_iter().unzip();
    (json!({"op":"tx","ops":inputs}), json!(outputs))
}
fn watch(name: &str, kind: &str) -> (Value, Value) {
    done(json!({"op":"watch","name":name,"kind":kind}))
}
fn log(name: &str, entries: Value) -> (Value, Value) {
    (json!({"op":"log","name":name}), entries)
}
fn calls(entries: Value) -> (Value, Value) {
    (json!({"op":"calls"}), entries)
}
fn view(records: Value, current: Value, auth: Value) -> Value {
    json!({"records":records,"current":current,"auth":auth})
}

#[test]
fn record_views_publish_only_committed_changes_and_skip_identical_updates() {
    let out = || json!(["loggedOut"]);
    let order = |value: i32| json!(["sortOrder", value]);
    let five = |attributes: Value| json!([5, attributes, null]);
    let three = json!([3, [["environment", "test"], ["support"]], null]);
    run(vec![
        open(),
        calls(json!([
            ["prepare", true],
            ["resolve", ["none"], true],
            ["resolve", null, false],
            ["finish"]
        ])),
        watch("records", "records"),
        log(
            "records",
            json!([view(json!([]), json!(null), json!(null))]),
        ),
        tx(vec![
            (json!({"op":"set","id":5,"attributes":[out()]}), json!(null)),
            (json!({"op":"records"}), json!([five(json!([out()]))])),
            (json!({"op":"current"}), json!(null)),
            (json!({"op":"setCurrent","id":5}), json!(null)),
            (json!({"op":"current"}), json!([5, [out()]])),
        ]),
        log(
            "records",
            json!([view(json!([five(json!([out()]))]), json!(5), json!(null))]),
        ),
        tx(vec![
            (json!({"op":"set","id":5,"attributes":[out()]}), json!(null)),
            (json!({"op":"keep","id":5}), json!(null)),
            (json!({"op":"remove","id":404}), json!(null)),
        ]),
        log("records", json!([])),
        tx(vec![
            (
                json!({"op":"set","id":3,"attributes":[["environment","test"],["support"]]}),
                json!(null),
            ),
            (
                json!({"op":"set","id":5,"attributes":[order(2)]}),
                json!(null),
            ),
        ]),
        log(
            "records",
            json!([view(
                json!([three, five(json!([order(2)]))]),
                json!(5),
                json!(null)
            )]),
        ),
        tx(vec![(json!({"op":"remove","id":5}), json!(null))]),
        log(
            "records",
            json!([view(json!([three]), json!(null), json!(null))]),
        ),
        (json!({"op":"sync"}), json!([[three], null])),
        tx(vec![(
            json!({"op":"createAuth","attributes":[["environment","production"]]}),
            json!(["n1", [["environment", "production"]]]),
        )]),
        log(
            "records",
            json!([view(
                json!([three]),
                json!(null),
                json!(["n1", [["environment", "production"]]])
            )]),
        ),
        tx(vec![
            (
                json!({"op":"auth"}),
                json!(["n1", [["environment", "production"]]]),
            ),
            (json!({"op":"removeAuth"}), json!(null)),
            (json!({"op":"auth"}), json!(null)),
        ]),
        log(
            "records",
            json!([view(json!([three]), json!(null), json!(null))]),
        ),
        tx(vec![(
            json!({"op":"create","attributes":[["support"]]}),
            json!("n2"),
        )]),
        log(
            "records",
            json!([view(
                json!([three, ["n2", [["support"]], null]]),
                json!(null),
                json!(null)
            )]),
        ),
        done(json!({"op":"unwatch","name":"records"})),
        tx(vec![(json!({"op":"remove","id":"n2"}), json!(null))]),
        log("records", json!([])),
        (
            json!({"op":"stored"}),
            json!({"records":[three],"ascending":true,"current":5}),
        ),
    ]);
}

#[test]
fn current_record_is_allocated_once_and_reported_only_when_identity_or_attributes_change() {
    let allocated = |name: &str, allocate: bool| {
        done(json!({"op":"watch","name":name,"kind":"current","allocate":allocate}))
    };
    run(vec![
        open(),
        allocated("passive", false),
        log("passive", json!([null])),
        allocated("active", true),
        log("active", json!([["n1", []]])),
        allocated("again", true),
        log("again", json!([["n1", []]])),
        tx(vec![(
            json!({"op":"set","id":"n1","attributes":[]}),
            json!(null),
        )]),
        log("active", json!([])),
        tx(vec![(
            json!({"op":"set","id":"n1","attributes":[["sortOrder",1]]}),
            json!(null),
        )]),
        log("active", json!([["n1", [["sortOrder", 1]]]])),
        tx(vec![(
            json!({"op":"set","id":"n1","attributes":[["sortOrder",2]]}),
            json!(null),
        )]),
        log("active", json!([["n1", [["sortOrder", 2]]]])),
        tx(vec![
            (json!({"op":"set","id":9,"attributes":[]}), json!(null)),
            (json!({"op":"setCurrent","id":9}), json!(null)),
        ]),
        log("active", json!([[9, []]])),
        tx(vec![(json!({"op":"remove","id":9}), json!(null))]),
        log("active", json!([null])),
        tx(vec![(json!({"op":"setCurrent","id":404}), json!(null))]),
        log("active", json!([])),
        (json!({"op":"temporary"}), json!("n2")),
        (
            json!({"op":"sync"}),
            json!([
                [["n1", [["sortOrder", 2]], null], ["n2", [], "current"]],
                null
            ]),
        ),
    ]);
}

#[test]
fn shared_data_notices_versions_and_login_tokens_persist_across_reopening() {
    let keys = |name: &str| done(json!({"op":"watch","name":name,"kind":"shared","keys":[1,2]}));
    run(vec![
        open(),
        keys("shared"),
        log("shared", json!([[null, null]])),
        done(json!({"op":"watch","name":"notice","kind":"notice","key":[7,8]})),
        log("notice", json!([null])),
        tx(vec![
            (json!({"op":"shared","key":1}), json!(null)),
            (json!({"op":"setShared","key":1,"add":10}), json!(null)),
            (json!({"op":"shared","key":1}), json!(10)),
            (json!({"op":"setShared","key":1,"add":5}), json!(null)),
            (json!({"op":"notice","key":[7,8]}), json!(null)),
            (json!({"op":"setNotice","key":[7,8],"value":3}), json!(null)),
            (json!({"op":"notice","key":[7,8]}), json!(3)),
            (json!({"op":"version"}), json!(0)),
            (json!({"op":"setVersion","value":12}), json!(null)),
            (json!({"op":"version"}), json!(12)),
            (json!({"op":"tokens"}), json!([])),
            (json!({"op":"setTokens","value":[[1,2,3],[]]}), json!(null)),
            (json!({"op":"tokens"}), json!([[1, 2, 3], []])),
        ]),
        log("shared", json!([[15, null]])),
        log("notice", json!([3])),
        tx(vec![
            (json!({"op":"setShared","key":99,"add":1}), json!(null)),
            (json!({"op":"setNotice","key":[7,9],"value":4}), json!(null)),
        ]),
        log("shared", json!([])),
        log("notice", json!([])),
        tx(vec![(
            json!({"op":"setShared","key":2,"add":7}),
            json!(null),
        )]),
        log("shared", json!([[15, 7]])),
        keys("later"),
        log("later", json!([[15, 7]])),
        tx(vec![
            (json!({"op":"setShared","key":1}), json!(null)),
            (json!({"op":"setNotice","key":[7,8]}), json!(null)),
        ]),
        log("shared", json!([[null, 7]])),
        log("notice", json!([null])),
        done(json!({"op":"release"})),
        done(json!({"op":"unwatch","name":"shared"})),
        done(json!({"op":"unwatch","name":"later"})),
        done(json!({"op":"unwatch","name":"notice"})),
        close(),
        calls(json!([
            ["prepare", true],
            ["resolve", ["none"], true],
            ["resolve", null, false],
            ["finish"]
        ])),
        open(),
        calls(json!([
            ["prepare", false],
            ["resolve", ["none"], true],
            ["resolve", null, false],
            ["finish"]
        ])),
        tx(vec![
            (json!({"op":"shared","key":1}), json!(null)),
            (json!({"op":"shared","key":2}), json!(7)),
            (json!({"op":"notice","key":[7,9]}), json!(4)),
            (json!({"op":"version"}), json!(12)),
            (json!({"op":"tokens"}), json!([[1, 2, 3], []])),
            (json!({"op":"clearNotices"}), json!(null)),
            (json!({"op":"notice","key":[7,9]}), json!(null)),
        ]),
        (
            json!({"op":"read","file":"login-tokens"}),
            json!(["AQID", ""]),
        ),
        done(json!({"op":"write","file":"login-tokens","utf8":"not json"})),
        tx(vec![(json!({"op":"tokens"}), json!([]))]),
    ]);
}

#[test]
fn access_challenge_changes_require_the_credential_resolver_to_accept_them() {
    let secured = || json!(["secured", "lock", "digits6"]);
    let numeric = || json!(["numeric", "1234"]);
    let policy =
        |resolve: &str, value: Value| done(json!({"op":"policy","resolve":resolve,"value":value}));
    let set = |value: Value| (json!({"op":"setChallenge","value":value}), json!(null));
    let get = |value: Value| (json!({"op":"challenge"}), value);
    run(vec![
        open(),
        done(json!({"op":"watch","name":"lock","kind":"challenge"})),
        log("lock", json!([["none"]])),
        calls(json!([
            ["prepare", true],
            ["resolve", ["none"], true],
            ["resolve", null, false],
            ["finish"],
            ["resolve", ["none"], true]
        ])),
        policy("fixed", secured()),
        tx(vec![set(numeric())]),
        calls(json!([["resolve", null, false]])),
        log("lock", json!([])),
        tx(vec![set(secured())]),
        log("lock", json!([secured()])),
        tx(vec![set(secured())]),
        log("lock", json!([])),
        policy("throw", secured()),
        tx(vec![set(numeric()), get(secured())]),
        log("lock", json!([])),
        policy("nil", secured()),
        tx(vec![set(numeric()), get(secured())]),
        policy("fixed", numeric()),
        calls(json!([
            ["resolve", null, false],
            ["resolve", null, false],
            ["resolve", null, false],
            ["resolve", secured(), true],
            ["resolve", null, false],
            ["resolve", secured(), true]
        ])),
        tx(vec![get(numeric())]),
        log("lock", json!([numeric()])),
        calls(json!([["resolve", secured(), true]])),
    ]);
}

#[test]
fn stored_passcode_is_migrated_at_launch_and_every_resolver_failure_keeps_the_lock() {
    let numeric = || json!(["numeric", "123456"]);
    let text = || json!(["text", "secret"]);
    let secured = || json!(["secured", "new", "alphanumeric"]);
    let policy = |fields: Value| done(fields);
    let marker = |exists: bool| {
        (
            json!({"op":"exists","file":"passcode-v1-metadata-clean"}),
            json!(exists),
        )
    };
    let launch = |fresh: bool, current: Value, probes: bool, finishes: bool| {
        let mut entries = vec![json!(["prepare", fresh]), json!(["resolve", current, true])];
        if probes {
            entries.push(json!(["resolve", null, false]));
        }
        if finishes {
            entries.push(json!(["finish"]));
        }
        calls(json!(entries))
    };
    let challenge = |value: Value| tx(vec![(json!({"op":"challenge"}), value)]);
    run(vec![
        policy(json!({"op":"policy","prepare":true,"finish":true})),
        open(),
        launch(true, json!(["none"]), true, true),
        marker(false),
        close(),
        policy(json!({"op":"policy","resolve":"confirm"})),
        open(),
        launch(false, json!(["none"]), true, true),
        marker(true),
        close(),
        open(),
        launch(false, json!(["none"]), false, true),
        close(),
        done(json!({"op":"removeFile","file":"passcode-v1-metadata-clean"})),
        policy(json!({"op":"policy","resolve":"fixed","value":numeric()})),
        open(),
        launch(false, json!(["none"]), false, true),
        marker(false),
        close(),
        policy(json!({"op":"policy","resolve":"throw"})),
        open(),
        launch(false, numeric(), false, false),
        marker(false),
        challenge(numeric()),
        calls(json!([["resolve", numeric(), true]])),
        close(),
        policy(json!({"op":"policy","resolve":"confirm"})),
        open(),
        launch(false, numeric(), false, true),
        marker(false),
        close(),
        policy(json!({"op":"policy","resolve":"fixed","value":text()})),
        open(),
        launch(false, numeric(), false, true),
        challenge(text()),
        calls(json!([["resolve", text(), true]])),
        close(),
        policy(json!({"op":"policy","resolve":"fixed","value":secured()})),
        done(json!({"op":"open","readOnly":true,"remove":false})),
        calls(json!([["prepare", false], ["resolve", text(), false]])),
        close(),
        done(json!({"op":"open","temporary":true})),
        calls(json!([["prepare", false], ["resolve", text(), false]])),
        close(),
        open(),
        launch(false, text(), true, true),
        challenge(secured()),
        calls(json!([["resolve", secured(), true]])),
        marker(true),
        close(),
        policy(json!({"op":"policy"})),
        open(),
        launch(false, secured(), false, true),
        challenge(secured()),
    ]);
}

#[test]
fn passcode_migration_probe_writes_the_legacy_lock_only_when_the_commit_runs() {
    let probe = |legacy: Value, mode: &str, error: &str| {
        (
            json!({"op":"migrationTest","legacy":legacy,"mode":mode}),
            json!(error),
        )
    };
    let numeric = || json!(["numeric", "1234"]);
    let text = || json!(["text", "abc"]);
    let unsupported = "Passcode migration tests require a writable, persistent account manager.";
    let invalid = "Passcode migration tests require a legacy passcode.";
    let challenge = |value: Value| tx(vec![(json!({"op":"challenge"}), value)]);
    run(vec![
        done(json!({"op":"policy","resolve":"confirm"})),
        done(json!({"op":"open","temporary":true})),
        probe(numeric(), "commit", unsupported),
        close(),
        open(),
        probe(json!(["none"]), "commit", invalid),
        probe(json!(["secured", "x", "digits4"]), "commit", invalid),
        probe(numeric(), "throw", "stopped before commit"),
        challenge(json!(["none"])),
        (
            json!({"op":"exists","file":"passcode-v1-metadata-clean"}),
            json!(true),
        ),
        probe(numeric(), "commit", "crash point"),
        (
            json!({"op":"exists","file":"passcode-v1-metadata-clean"}),
            json!(false),
        ),
        challenge(numeric()),
        probe(text(), "commit", "crash point"),
        close(),
        open(),
        challenge(text()),
    ]);
}

#[test]
fn missing_state_file_is_rebuilt_from_database_metadata_but_not_accepted_read_only() {
    let numeric = || json!(["numeric", "1234"]);
    let read_only = |opened: bool| (json!({"op":"openReadOnly"}), json!(opened));
    run(vec![
        read_only(false),
        done(json!({"op":"policy","resolve":"fixed","value":numeric()})),
        open(),
        tx(vec![
            (
                json!({"op":"set","id":5,"attributes":[["support"]]}),
                json!(null),
            ),
            (json!({"op":"setCurrent","id":5}), json!(null)),
        ]),
        close(),
        done(json!({"op":"policy"})),
        read_only(true),
        (json!({"op":"sync"}), json!([[[5, [["support"]], null]], 5])),
        (json!({"op":"release"}), Value::Null),
        close(),
        done(json!({"op":"removeFile","file":"atomic-state"})),
        read_only(false),
        (json!({"op":"stored"}), Value::Null),
        calls(json!([
            ["prepare", true],
            ["resolve", ["none"], true],
            ["finish"],
            ["prepare", false],
            ["resolve", numeric(), false],
            ["prepare", false]
        ])),
        open(),
        calls(json!([
            ["prepare", false],
            ["resolve", numeric(), true],
            ["finish"]
        ])),
        (json!({"op":"sync"}), json!([[], null])),
        tx(vec![(json!({"op":"challenge"}), numeric())]),
        (
            json!({"op":"stored"}),
            json!({"records":[],"ascending":true,"current":null}),
        ),
        close(),
        done(json!({"op":"write","file":"atomic-state","utf8":"{"})),
        read_only(false),
        (json!({"op":"stored"}), Value::Null),
    ]);
}

#[test]
fn legacy_and_partial_state_files_decode_without_losing_the_lock() {
    let state = |text: &str| done(json!({"op":"write","file":"atomic-state","utf8":text}));
    let stored = |records: Value, current: Value| {
        (
            json!({"op":"stored"}),
            json!({"records":records,"ascending":true,"current":current}),
        )
    };
    let challenge = |value: Value| {
        vec![
            open(),
            tx(vec![(json!({"op":"challenge"}), value)]),
            close(),
        ]
    };
    let record = |id: i64| format!(r#"{{"id":"{id}","attributes":[]}}"#);
    let mut steps = vec![
        state(&format!(
            r#"{{"records":[{{"rawValue":8}},{},{{"rawValue":-3}},{}],"currentRecordId":{{"rawValue":8}}}}"#,
            record(8),
            record(-3)
        )),
        stored(json!([[-3, [], null], [8, [], null]]), json!(8)),
        state(r#"{"records":[],"currentRecordId":"not a number"}"#),
        (json!({"op":"stored"}), Value::Null),
        state(r#"{"records":[],"accessChallengeData":{"futureLock":{}}}"#),
    ];
    steps.extend(challenge(json!(["secured", "invalid", "alphanumeric"])));
    steps.push(done(json!({"op":"removeFile","file":"db"})));
    steps.push(state(r#"{"records":[],"accessChallengeData":{}}"#));
    steps.extend(challenge(json!(["none"])));
    let numeric = || json!(["numeric", "1234"]);
    steps.extend([
        done(json!({"op":"policy","resolve":"fixed","value":numeric()})),
        open(),
        close(),
        done(json!({"op":"policy"})),
        state(r#"{"records":[]}"#),
    ]);
    steps.extend(challenge(numeric()));
    steps.push((
        json!({"op":"read","file":"atomic-state"}),
        json!({"records":[],"accessChallengeData":{"numericalPassword":"1234"}}),
    ));
    run(steps);
}

#[test]
fn media_key_is_created_once_for_an_encrypted_manager_and_reused_by_every_later_open() {
    let default = |value: bool| done(json!({"op":"mediaDefault","value":value}));
    let media = |configured: bool, writes: bool, same: Value| {
        (
            json!({"op":"media"}),
            json!({"configured":configured,"writes":writes,"sameKey":same}),
        )
    };
    let encrypted = || done(json!({"op":"open","encrypted":false}));
    let params = |temporary: bool, read_only: bool, remove: bool, force: Value, result: Value| {
        (
            json!({"op":"params","temporary":temporary,"readOnly":read_only,"remove":remove,"encrypted":force}),
            result,
        )
    };
    run(vec![
        params(false, false, true, json!(null), json!([null, null, true])),
        params(true, false, true, json!(null), json!([null, null, true])),
        params(false, true, true, json!(null), json!([null, null, false])),
        params(false, false, false, json!(null), json!([null, null, false])),
        params(false, false, true, json!(true), json!([true, true, true])),
        params(true, false, true, json!(true), json!([false, false, false])),
        params(false, true, true, json!(true), json!([false, false, false])),
        params(
            false,
            false,
            false,
            json!(false),
            json!([false, false, false]),
        ),
        default(false),
        encrypted(),
        media(false, false, json!(null)),
        close(),
        default(true),
        done(json!({"op":"open"})),
        media(false, false, json!(null)),
        close(),
        encrypted(),
        media(true, true, json!(true)),
        close(),
        encrypted(),
        media(true, true, json!(true)),
        close(),
        default(false),
        done(json!({"op":"open"})),
        media(true, false, json!(true)),
        close(),
        (json!({"op":"openReadOnly"}), json!(true)),
        media(true, false, json!(true)),
    ]);
}

#[test]
fn read_only_open_reports_a_missing_database_or_a_wrong_key_instead_of_trapping() {
    let read_only = |key: i32, opened: bool| {
        (
            json!({"op":"openReadOnly","encrypted":true,"key":key}),
            json!(opened),
        )
    };
    run(vec![
        done(json!({"op":"open","encrypted":true})),
        close(),
        read_only(3, true),
        close(),
        read_only(9, false),
        done(json!({"op":"removeFile","file":"db"})),
        read_only(3, false),
    ]);
}

#[test]
fn failed_state_file_writes_are_retried_after_five_seconds_with_the_latest_records() {
    let set = |id: i64| {
        tx(vec![(
            json!({"op":"set","id":id,"attributes":[]}),
            json!(null),
        )])
    };
    run(vec![
        open(),
        set(1),
        done(json!({"op":"block","file":"atomic-state"})),
        set(2),
        set(3),
        (json!({"op":"stored"}), json!(null)),
        done(json!({"op":"unblock","file":"atomic-state"})),
        (
            json!({"op":"stored"}),
            json!({"records":[[1,[],null]],"ascending":true,"current":null}),
        ),
        done(json!({"op":"waitStored","records":3})),
        (
            json!({"op":"stored"}),
            json!({"records":[[1,[],null],[2,[],null],[3,[],null]],"ascending":true,"current":null}),
        ),
    ]);
}
