use serde_json::{json, Value};

fn run(input: Value, expected: Vec<Value>) {
    super::require_linked_backend();
    let actions = input["actions"].clone();
    let output = crate::common::batch("linked-peers_engine_peer", &[input]).remove(0);
    let trace = output["trace"].as_array().unwrap();
    for (index, value) in expected.iter().enumerate() {
        assert_eq!(&trace[index], value, "action {}", actions[index]);
    }
    assert_eq!(trace.len(), expected.len());
}

fn described(fields: Value) -> Value {
    let mut base = json!({"id":null,"address":null,"usernames":[],"index":["title","",[]],"title":"","restriction":null,"letters":[],
        "images":[],"small":null,"large":null,"deleted":false,"scam":false,"fake":false,"verified":false,"premium":false,
        "subscription":false,"service":false,"nameColor":null,"verification":null,"profileColor":null,"effective":null,"emoji":null,
        "background":null,"profileBackground":null,"copy":false,"monoforum":false,"associated":null,"container":null,
        "customName":false,"sensitive":false});
    for (key, value) in fields.as_object().unwrap() {
        assert!(base.get(key).is_some(), "{key}");
        base[key] = value.clone();
    }
    base
}

fn peers() -> Value {
    let user = json!({"kind":"user","id":42,"first":"ada","last":"lovelace","phone":"555","username":"legacy",
        "usernames":[["parked",1],["live",3]],"flags":17,"photo":[[640,640],[80,80],[160,160]],
        "restriction":[["android","a","A"],["ios","sensitive","S"],["ios-android","porn","P"],["all","terms","T"]],
        "nameColor":3,"profileColor":4,"emojiFile":900,"background":901,"profileBackground":902,"verification":903});
    let group = json!({"kind":"group","id":5,"title":"crew","copy":true,"photo":[[90,90]]});
    let channel = json!({"kind":"channel","id":9,"title":"news","username":"news_c","flags":325,"subscription":500,"nameColor":9,
        "gift":[77,13],"background":30,"profileBackground":31,"verification":40,"community":8,
        "restriction":[["all","x","blocked"]]});
    let community = json!({"kind":"community","id":8,"title":"hub"});
    let secret = json!({"kind":"secret","id":3,"regular":42});
    let mut renamed = group.clone();
    renamed["title"] = json!("other");
    json!({
        "u": user, "u2": user, "g": group, "g2": group, "g3": renamed, "c": channel, "c2": channel, "k": community,
        "k2": community, "s": secret, "s2": secret,
        "d": {"kind":"user","id":14,"flags":12},
        "f": {"kind":"user","id":777000,"first":"Telegram"},
        "l": {"kind":"user","id":333000,"last":"zed"},
        "r": {"kind":"user","id":708513,"phone":"7"},
        "v": {"kind":"user","id":489000},
        "e": {"kind":"group","id":6},
        "m": {"kind":"channel","id":10,"flags":8192,"monoforum":9},
        "z": {"kind":"community","id":11},
        "h": {"kind":"channel","id":12,"title":"x","profileColor":2,"nameColor":5,"usernames":[["off",1]],"username":"fallback"}
    })
}

#[test]
fn engine_peer_exposes_every_wrapped_property_for_each_peer_kind() {
    let describe = |name: &str| json!(["describe", name, [], []]);
    let actions = json!([
        describe("u"),
        ["describe", "u", ["porn"], []],
        ["describe", "u", [], ["android"]],
        describe("d"),
        describe("f"),
        describe("l"),
        describe("r"),
        describe("v"),
        describe("g"),
        describe("e"),
        describe("c"),
        describe("m"),
        describe("h"),
        describe("k"),
        describe("z"),
        describe("s")
    ]);
    let user = described(
        json!({"id":[0,42],"address":"live","usernames":[["parked",1],["live",3]],
        "index":["person","ada","lovelace",["parked","live"],"555"],"title":"ada lovelace","restriction":"P","letters":["A","L"],
        "images":[[640,640],[80,80],[160,160]],"small":[80,80],"large":[640,640],"verified":true,"premium":true,"nameColor":3,
        "verification":903,"profileColor":4,"effective":4,"emoji":900,"background":901,"profileBackground":902,
        "customName":true,"sensitive":true}),
    );
    let mut ignored = user.clone();
    ignored["restriction"] = json!("T");
    let mut added = user.clone();
    added["restriction"] = json!("A");
    run(
        json!({"peers":peers(),"actions":actions}),
        vec![
            user,
            ignored,
            added,
            described(
                json!({"id":[0,14],"index":["person","","",[],null],"deleted":true,"scam":true,"fake":true,"nameColor":0}),
            ),
            described(
                json!({"id":[0,777000],"index":["person","Telegram","",[],null],"title":"Telegram","letters":["T"],
                "service":true,"nameColor":0}),
            ),
            described(
                json!({"id":[0,333000],"index":["person","","zed",[],null],"title":"zed","letters":["Z"],"service":true,
                "nameColor":3}),
            ),
            described(
                json!({"id":[0,708513],"index":["person","","",[],"7"],"title":"7","deleted":true,"service":true,"nameColor":1}),
            ),
            described(
                json!({"id":[0,489000],"index":["person","","",[],null],"deleted":true,"service":true,"nameColor":1}),
            ),
            described(
                json!({"id":[1,5],"index":["title","crew",[]],"title":"crew","letters":["C"],"images":[[90,90]],"small":[90,90],
                "large":[90,90],"copy":true,"customName":true}),
            ),
            described(json!({"id":[1,6],"customName":true})),
            described(
                json!({"id":[2,9],"address":"news_c","index":["title","news",["news_c"]],"title":"news","restriction":"blocked",
                "letters":["N"],"scam":true,"fake":true,"verified":true,"subscription":true,"nameColor":9,"verification":40,
                "effective":13,"emoji":["gift",2],"background":30,"profileBackground":77,"copy":true,"container":[2,8],
                "customName":true}),
            ),
            described(json!({"id":[2,10],"nameColor":3,"monoforum":true,"associated":[2,9]})),
            described(
                json!({"id":[2,12],"address":"fallback","usernames":[["off",1]],"index":["title","x",["off"]],"title":"x",
                "letters":["X"],"nameColor":5,"profileColor":2,"effective":2}),
            ),
            described(
                json!({"id":[2,8],"index":["title","hub",[]],"title":"hub","letters":["H"],"customName":true}),
            ),
            described(json!({"id":[2,11],"customName":true})),
            described(json!({"id":[3,3],"associated":[0,42],"customName":true})),
        ],
    );
}

#[test]
fn engine_peer_equality_wrapping_and_rendered_peers_follow_the_wrapped_values() {
    let names = ["u", "u2", "g", "g2", "g3", "c", "c2", "k", "k2", "s", "s2"];
    let groups = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5];
    let matrix: Vec<Vec<u8>> = groups
        .iter()
        .map(|left| groups.iter().map(|right| u8::from(left == right)).collect())
        .collect();
    run(
        json!({"peers":peers(),"actions":[
            ["equal", names],
            ["roundTrip", names],
            ["rendered", "c", []],
            ["rendered", "g", ["u"]],
            ["rendered", "s", ["u"]],
            ["rendered", "s", []],
            ["rendered", "m", ["c"]],
            ["renderedMissing", "u", "g"],
            ["renderedMessage", "u"]
        ]}),
        vec![
            json!(matrix),
            json!(vec![true; 11]),
            json!([[2, 9], [2, 9], [2, 9], true, true, true]),
            json!([[1, 5], [1, 5], [1, 5], false, true, true]),
            json!([[3, 3], [0, 42], [0, 42], false, true, true]),
            json!([[3, 3], null, null, true, true, true]),
            json!([[2, 10], [2, 10], [2, 9], false, true, true]),
            json!([true, true, false, true, false]),
            json!([[0, 42], [0, 42]]),
        ],
    );
}

#[test]
fn presence_notification_and_status_settings_convert_both_ways() {
    let statuses = json!([
        ["none", 0],
        ["present", 100],
        ["recently", 1],
        ["lastWeek", 0],
        ["lastMonth", 1],
        ["present", 50],
        ["recently", 0]
    ]);
    let presences = json!([
        ["none", 0, 1],
        ["present", 100, 2],
        ["recently", 1, 3],
        ["lastWeek", 1, 4],
        ["lastMonth", 0, 5]
    ]);
    let presence = |name: &str, raw: &str, argument: u32, activity: u32| {
        json!([[name, argument], activity, [raw, argument], activity, true])
    };
    let settings = json!([
        ["default", "none", "default", [0, 0, "default"]],
        ["unmuted", "default", "show", [1, 1, "none"]],
        [100, ["classic", 3], "hide", [2, 2, ["modern", 4]]],
        [2147483647, ["modern", 5], "default", [0, 1, ["cloud", 7]]],
        [0, ["cloud", 8], "show", [1, 2, ["classic", 2]]]
    ]);
    let converted: Vec<Value> = settings
        .as_array()
        .unwrap()
        .iter()
        .map(|value| {
            let mut row = value.as_array().unwrap().clone();
            row.push(json!(true));
            json!(row)
        })
        .collect();
    run(
        json!({"peers":{},"actions":[
            ["sortStatuses", statuses],
            ["presence", presences],
            ["settings", settings],
            ["muteStates"],
            ["statusSettings", 514, "Title", 5, true],
            ["statusSettings", 8, null, null, null]
        ]}),
        vec![
            json!([6, 0, 2, 4, 5, 1, 2]),
            json!([
                presence("longTimeAgo", "none", 0, 1),
                presence("present", "present", 100, 2),
                presence("recently", "recently", 1, 3),
                presence("lastWeek", "lastWeek", 1, 4),
                presence("lastMonth", "lastMonth", 0, 5)
            ]),
            json!(converted),
            json!([true, true, true]),
            json!([514, "Title", 5, true, true, true, true]),
            json!([8, null, null, null, false, false, true]),
        ],
    );
}

#[test]
fn index_names_match_prefixes_and_the_token_array_overload_checks_only_the_first_token() {
    let queries = json!(["alp", "bet gam", "beta x", "x beta", ""]);
    let title = json!(["title", "Alpha Beta", ["gamma"]]);
    let index = |name: Value,
                 queries: Value,
                 empty: bool,
                 text: Value,
                 tokens: Value,
                 forward: &str,
                 backward: &str| {
        (
            json!(["indexName", name, queries]),
            json!([empty, text, tokens, forward, backward, name]),
        )
    };
    let cases = [
        index(
            title,
            queries,
            false,
            json!([true, true, false, false, false]),
            json!([true, true, true, false, false]),
            "Alpha Beta",
            "Alpha Beta",
        ),
        index(
            json!(["title", "", []]),
            json!(["a"]),
            true,
            json!([false]),
            json!([false]),
            "",
            "",
        ),
        index(
            json!(["title", "", ["abc"]]),
            json!(["a", "b"]),
            false,
            json!([true, false]),
            json!([true, false]),
            "",
            "",
        ),
        index(
            json!(["person", "Ann", "Lee", [], null]),
            json!(["lee an", "nn"]),
            false,
            json!([true, false]),
            json!([true, false]),
            "AnnLee",
            "LeeAnn",
        ),
        index(
            json!(["person", "", "", [], ""]),
            json!(["a"]),
            true,
            json!([false]),
            json!([false]),
            "",
            "",
        ),
        index(
            json!(["person", "", "", [], "555"]),
            json!(["55"]),
            false,
            json!([true]),
            json!([true]),
            "",
            "",
        ),
        index(
            json!(["person", "", "Zed", [], null]),
            json!(["z"]),
            false,
            json!([true]),
            json!([true]),
            "Zed",
            "Zed",
        ),
        index(
            json!(["person", "", "", ["q"], null]),
            json!(["q"]),
            false,
            json!([true]),
            json!([true]),
            "",
            "",
        ),
    ];
    let actions: Vec<Value> = cases.iter().map(|case| case.0.clone()).collect();
    run(
        json!({"peers":{},"actions":actions}),
        cases.iter().map(|case| case.1.clone()).collect(),
    );
}

#[test]
fn global_notification_settings_round_trip_through_the_engine_values() {
    let categories = json!([
        [true, false, ["cloud", 1], [0, 0, "default"]],
        [false, true, "none", [1, 1, ["modern", 2]]],
        [true, true, ["classic", 3], [2, 2, "none"]]
    ]);
    let reaction = json!([1, 2, 1, ["modern", 6]]);
    run(
        json!({"peers":{},"actions":[
            ["global", categories, reaction, false],
            ["global", categories, [0, 0, 0, "default"], true]
        ]}),
        vec![
            json!([categories, reaction, false, true]),
            json!([categories, [0, 0, 0, "default"], true, true]),
        ],
    );
}
