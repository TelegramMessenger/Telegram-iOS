use serde_json::{json, Value};

const ANN: i64 = 10;
const BOB: i64 = 20;
const ME: i64 = 1000;

const UNSENT: u32 = 1;
const FAILED: u32 = 2;
const INCOMING: u32 = 4;

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_outgoing", inputs)
}

fn local_file(id: i64) -> String {
    format!("telegram-local-file-{id}")
}

fn stored(namespace: i32, id: i32, text: &str, attributes: Value, media: Value) -> Value {
    json!([[namespace, id], UNSENT, text, null, null, attributes, media])
}

fn send(content: Value, extra: Value) -> Value {
    let mut action = json!({"do": "send", "to": ANN, "content": content});
    for (key, value) in extra.as_object().unwrap() {
        action[key] = value.clone();
    }
    action
}

#[test]
fn unsent_and_failed_messages_report_every_upload_resource() {
    let out = run(&[json!({
        "peers": [{"id": ANN}],
        "messages": [
            {"id": [ANN, 1, 1], "flags": UNSENT, "media": [
                {"image": 1, "sizes": [11, 12], "video": {"file": 13, "previews": [14]}}
            ]},
            {"id": [ANN, 1, 2], "flags": FAILED, "media": [
                {"paid": [{"image": 2, "sizes": [21]}, null, {"file": 22}]}
            ]},
            {"id": [ANN, 1, 3], "flags": UNSENT, "media": [{"contact": true}],
                "rich": [{"file": 31}], "full": [{"file": 32}]},
            {"id": [ANN, 0, 4], "flags": INCOMING, "media": [{"file": 41}]},
            {"id": [ANN, 1, 5], "flags": UNSENT, "media": [{"file": 51, "previews": [52, 53]}]}
        ],
        "actions": [{"do": "resources"}]
    })]);
    let mut resources: Vec<String> = out[0][0]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x.as_str().unwrap().to_string())
        .collect();
    resources.sort();
    let expected: Vec<String> = [11, 12, 13, 14, 21, 22, 31, 32, 51, 52, 53]
        .into_iter()
        .map(local_file)
        .collect();
    assert_eq!(resources, expected);
}

#[test]
fn text_and_file_content_is_queued_with_its_send_options() {
    let out = run(&[json!({
        "peers": [{"id": ME}, {"id": ANN}],
        "messages": [{"id": [ANN, 0, 5], "flags": INCOMING}],
        "actions": [
            send(
                json!({"kind": "text", "text": "hi all", "entities": [[3, 6]]}),
                json!({"silent": true, "stars": 7, "reply": 5})
            ),
            send(
                json!({"kind": "text", "text": "later"}),
                json!({"schedule": 2000000000})
            ),
            send(json!({"kind": "file", "file": 61}), json!({"story": [ANN, 9]}))
        ]
    })]);
    assert_eq!(
        out[0],
        json!([
            [stored(
                1,
                1,
                "hi all",
                json!([
                    ["info"],
                    ["notification", 1],
                    ["paid", 7, false],
                    ["entities", [[3, 6]]],
                    ["reply", 5]
                ]),
                json!([])
            )],
            [[
                [4, 1],
                UNSENT,
                "later",
                null,
                2000000000,
                [["info"], ["schedule", 2000000000, null]],
                []
            ]],
            [stored(
                1,
                2,
                "",
                json!([["info"], ["story", ANN, 9]]),
                json!([["file", local_file(61)]])
            )]
        ])
    );
}

#[test]
fn bot_results_are_queued_without_the_via_label_or_dropped() {
    let out = run(&[json!({
        "peers": [{"id": ME}, {"id": ANN}, {"id": BOB}],
        "actions": [
            send(
                json!({"kind": "context", "bot": BOB, "query": 77, "id": "a", "type": "gif", "caption": "moving", "file": 71}),
                json!({"silent": true})
            ),
            send(
                json!({"kind": "context", "bot": BOB, "query": 77, "id": "b", "type": "article", "caption": "none"}),
                json!({})
            ),
            send(
                json!({"kind": "prepared", "bot": BOB, "query": 88, "id": "c", "type": "document", "caption": "doc", "file": 72}),
                json!({"stars": 3})
            )
        ]
    })]);
    assert_eq!(
        out[0],
        json!([
            [stored(
                1,
                1,
                "moving",
                json!([["info"], ["context", 77, "a", true], ["notification", 1]]),
                json!([["file", local_file(71)]])
            )],
            "completed",
            [stored(
                1,
                2,
                "doc",
                json!([["info"], ["context", 88, "c", true], ["paid", 3, false]]),
                json!([["file", local_file(72)]])
            )]
        ])
    );
}
