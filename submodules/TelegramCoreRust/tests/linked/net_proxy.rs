use serde_json::{json, Value};

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        let count = row.as_array().unwrap().len();
        actions.extend(step);
        actions.push(json!(["take", count]));
        expected.push(row);
    }
    let out = crate::common::batch("linked-net_proxy", &[json!({"dc": 4, "actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, expected)) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(unordered(row), unordered(expected), "step {index}");
    }
}

fn unordered(row: &Value) -> Vec<String> {
    let entries = row.as_array().unwrap();
    let mut result: Vec<String> = entries.iter().map(Value::to_string).collect();
    if entries
        .iter()
        .any(|entry| entry[0] == "probe" || entry[0] == "disposed")
    {
        result.sort();
    }
    result
}

fn socks(host: &str) -> Value {
    json!({"host": host, "port": 1080, "kind": "socks", "user": "u", "password": "p"})
}

fn mtp(host: &str) -> Value {
    json!({"host": host, "port": 443, "kind": "mtp"})
}

fn web(host: &str) -> Value {
    json!({"host": host, "port": 8443, "kind": "web"})
}

fn socks_probe(host: &str) -> Value {
    json!(["probe", 4, host, 1080, "u", "p", null])
}

fn mtp_probe(host: &str) -> Value {
    json!(["probe", 4, host, 443, null, null, [1, 2]])
}

#[test]
fn a_network_without_a_prober_answers_not_available_at_once() {
    run(vec![(
        vec![
            json!(["probe", "none"]),
            json!(["single", "a", socks("a.example")]),
        ],
        json!([["status", "a", "notAvailable"], ["completed", "a"]]),
    )]);
}

#[test]
fn a_single_status_follows_the_prober_for_the_master_datacenter() {
    run(vec![
        (
            vec![
                json!(["probe", "scripted"]),
                json!(["single", "a", mtp("a.example")]),
            ],
            json!([mtp_probe("a.example")]),
        ),
        (
            vec![json!(["status", "a.example", 0.25])],
            json!([["status", "a", 0.25]]),
        ),
        (
            vec![json!(["dispose", "a"])],
            json!([["disposed", "a.example"]]),
        ),
    ]);
}

#[test]
fn statuses_start_empty_probe_each_server_but_web_ones_and_publish_on_every_answer() {
    run(vec![
        (
            vec![
                json!(["probe", "scripted"]),
                json!(["start"]),
                json!(["subscribe", "s"]),
            ],
            json!([["statuses", "s", []]]),
        ),
        (
            vec![json!([
                "servers",
                [
                    socks("a.example"),
                    web("w.example"),
                    mtp("b.example"),
                    socks("a.example")
                ]
            ])],
            json!([socks_probe("a.example"), mtp_probe("b.example")]),
        ),
        (
            vec![json!(["status", "b.example", 0.5])],
            json!([[
                "statuses",
                "s",
                [
                    ["a.example", 1080, "socks", "checking"],
                    ["b.example", 443, "mtp", 0.5]
                ]
            ]]),
        ),
        (
            vec![json!(["status", "a.example", "notAvailable"])],
            json!([[
                "statuses",
                "s",
                [
                    ["a.example", 1080, "socks", "notAvailable"],
                    ["b.example", 443, "mtp", 0.5]
                ]
            ]]),
        ),
        (
            vec![json!(["status", "a.example", "checking"])],
            json!([[
                "statuses",
                "s",
                [
                    ["a.example", 1080, "socks", "checking"],
                    ["b.example", 443, "mtp", 0.5]
                ]
            ]]),
        ),
        (
            vec![json!(["subscribe", "late"])],
            json!([[
                "statuses",
                "late",
                [
                    ["a.example", 1080, "socks", "checking"],
                    ["b.example", 443, "mtp", 0.5]
                ]
            ]]),
        ),
        (vec![json!(["dispose", "late"])], json!([])),
    ]);
}

#[test]
fn a_changed_list_keeps_known_probes_and_publishes_only_when_a_server_leaves() {
    run(vec![
        (
            vec![
                json!(["probe", "scripted"]),
                json!(["start"]),
                json!(["subscribe", "s"]),
                json!(["servers", [socks("a.example"), mtp("b.example")]]),
            ],
            json!([
                ["statuses", "s", []],
                socks_probe("a.example"),
                mtp_probe("b.example")
            ]),
        ),
        (
            vec![json!(["status", "a.example", 1.5])],
            json!([[
                "statuses",
                "s",
                [
                    ["a.example", 1080, "socks", 1.5],
                    ["b.example", 443, "mtp", "checking"]
                ]
            ]]),
        ),
        (
            vec![json!([
                "servers",
                [mtp("b.example"), socks("a.example"), mtp("c.example")]
            ])],
            json!([mtp_probe("c.example")]),
        ),
        (
            vec![json!(["servers", [socks("a.example"), mtp("c.example")]])],
            json!([
                ["disposed", "b.example"],
                [
                    "statuses",
                    "s",
                    [
                        ["a.example", 1080, "socks", 1.5],
                        ["c.example", 443, "mtp", "checking"]
                    ]
                ]
            ]),
        ),
        (vec![json!(["release"])], json!([])),
        (
            vec![json!(["dispose", "s"])],
            json!([["disposed", "a.example"], ["disposed", "c.example"]]),
        ),
    ]);
}

#[test]
fn switching_every_server_to_web_clears_the_published_statuses() {
    run(vec![
        (
            vec![
                json!(["probe", "scripted"]),
                json!(["start"]),
                json!(["subscribe", "s"]),
                json!(["servers", [socks("a.example")]]),
            ],
            json!([["statuses", "s", []], socks_probe("a.example")]),
        ),
        (
            vec![json!(["servers", [web("a.example")]])],
            json!([["disposed", "a.example"], ["statuses", "s", []]]),
        ),
    ]);
}
