use serde_json::{json, Value};

fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_send_updates", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn add(id: i32, text: &str) -> Value {
    json!({"op":"add","id":id,"text":text})
}
fn with(mut action: Value, key: &str, value: Value) -> Value {
    action[key] = value;
    action
}
fn emit(request: usize, value: Value) -> Value {
    json!({"op":"emit","request":request,"value":value})
}
fn cancel(id: i32) -> Value {
    json!({"op":"cancel","id":id})
}
fn start(index: usize, id: i32, text: &str) -> Value {
    json!(["start", index, id, text, [], null, false])
}
fn dispose(index: usize) -> Value {
    json!(["dispose", index])
}
fn completion(index: usize, result: &str) -> Value {
    json!(["completion", index, result])
}
fn pending(id: i32, text: &str, progress: i64) -> Value {
    json!([id, text, progress, "keep", -1, false, false, null])
}
fn values(entries: Vec<Value>) -> Value {
    json!(["values", entries])
}

#[test]
fn each_request_outcome_completes_once_in_order() {
    let actions = vec![
        add(1, "a"),
        emit(0, json!(["progress", 0.5])),
        emit(0, json!(["progress", 0.5])),
        add(1, "b"),
        emit(0, json!(["done", true])),
        emit(1, json!(["done", true])),
        add(1, "c"),
        emit(2, json!(["done", false])),
        add(1, "d"),
        emit(3, json!(["completed"])),
        add(1, "e"),
        emit(4, json!(["error", "textTooLong"])),
        add(2, "x"),
        cancel(2),
        cancel(2),
        add(3, "y"),
        json!({"op":"release"}),
        emit(6, json!(["done", true])),
    ];
    let results = batch(vec![json!({ "script": actions })]);

    assert_eq!(
        results[0],
        json!([
            values(vec![]),
            values(vec![pending(1, "a", 0)]),
            start(0, 1, "a"),
            values(vec![pending(1, "a", 500)]),
            dispose(0),
            values(vec![pending(1, "b", 0)]),
            start(1, 1, "b"),
            completion(0, "superseded"),
            dispose(1),
            values(vec![]),
            completion(1, "applied"),
            values(vec![pending(1, "c", 0)]),
            start(2, 1, "c"),
            dispose(2),
            values(vec![]),
            completion(2, "unconfirmed"),
            values(vec![pending(1, "d", 0)]),
            start(3, 1, "d"),
            dispose(3),
            values(vec![]),
            completion(3, "unconfirmed"),
            values(vec![pending(1, "e", 0)]),
            start(4, 1, "e"),
            dispose(4),
            values(vec![]),
            ["error", 1, "textTooLong"],
            completion(4, "failed textTooLong"),
            values(vec![pending(2, "x", 0)]),
            start(5, 2, "x"),
            dispose(5),
            values(vec![]),
            completion(5, "cancelled"),
            values(vec![pending(3, "y", 0)]),
            start(6, 3, "y"),
            dispose(6),
            completion(6, "interrupted"),
        ])
    );
}

#[test]
fn pending_value_is_published_only_when_a_field_changes() {
    let base = add(1, "t");
    let entities = with(base.clone(), "entities", json!(1));
    let preview = with(entities.clone(), "disableUrlPreview", json!(true));
    let media = with(preview.clone(), "media", json!(5));
    let inverted = with(media.clone(), "invert", json!(true));
    let rich = with(inverted.clone(), "rich", json!("r"));
    let renamed = with(rich.clone(), "text", json!("u"));
    let mut full = with(renamed.clone(), "stickers", json!([9, 8]));
    full = with(full, "leading", json!(true));
    let actions = vec![
        base.clone(),
        base,
        entities,
        preview,
        media,
        inverted.clone(),
        inverted,
        rich,
        renamed.clone(),
        emit(8, json!(["progress", 0.25])),
        renamed,
        json!({"op":"transform"}),
        full,
        add(2, "second"),
    ];
    let results = batch(vec![json!({ "script": actions })]);

    let value = |text: &str,
                 progress: i64,
                 media: Value,
                 entities: i64,
                 invert: bool,
                 preview: bool,
                 rich: Value| {
        json!([1, text, progress, media, entities, invert, preview, rich])
    };
    let published: Vec<Value> = results[0]
        .as_array()
        .unwrap()
        .iter()
        .filter(|entry| entry[0] == "values")
        .map(|entry| entry[1].clone())
        .collect();
    let null = Value::Null;
    let last = value("u", 0, json!(5), 1, true, true, json!(1));
    assert_eq!(
        published,
        vec![
            json!([]),
            json!([value("t", 0, json!("keep"), -1, false, false, null.clone())]),
            json!([value("t", 0, json!("keep"), 1, false, false, null.clone())]),
            json!([value("t", 0, json!("keep"), 1, false, true, null.clone())]),
            json!([value("t", 0, json!(5), 1, false, true, null.clone())]),
            json!([value("t", 0, json!(5), 1, true, true, null)]),
            json!([value("t", 0, json!(5), 1, true, true, json!(1))]),
            json!([last.clone()]),
            json!([value("u", 250, json!(5), 1, true, true, json!(1))]),
            json!([last.clone()]),
            json!([last, pending(2, "second", 0)]),
        ]
    );
    let starts: Vec<Value> = results[0]
        .as_array()
        .unwrap()
        .iter()
        .filter(|entry| entry[0] == "start")
        .cloned()
        .collect();
    assert_eq!(starts.len(), 12);
    assert_eq!(starts[0], start(0, 1, "t"));
    assert_eq!(starts[10], json!(["start", 10, 1, "u", [8, 9], true, true]));
    assert_eq!(
        starts[11],
        json!(["start", 11, 2, "second", [], null, true])
    );
}

#[test]
fn account_manager_sends_real_edit_requests() {
    let edit = |id: i32, text: &str| json!({"op":"add","id":id,"text":text,"completion":true});
    let store = json!({"op":"store","id":5});
    let read = json!({"op":"values"});
    let sent = vec![
        edit(9, "gone"),
        json!({"op":"add","id":9,"text":"gone","completion":false}),
        store.clone(),
        edit(5, "new"),
        read.clone(),
    ];
    let cancelled = vec![
        json!({"op":"transform"}),
        store,
        with(edit(5, "new"), "cancel", json!(true)),
        read,
    ];
    let results = batch(vec![
        json!({"account":sent,"replies":{"messages.editMessage":["MESSAGE_TOO_LONG"]}}),
        json!({"account":cancelled,"replies":{}}),
    ]);

    assert_eq!(
        results[0],
        json!({"trace":["unconfirmed","settled","failed textTooLong",[]],"errors":[[5,"textTooLong"]],"calls":0,"requests":1})
    );
    assert_eq!(results[1]["trace"], json!(["cancelled", []]));
    assert_eq!(results[1]["errors"], json!([]));
    assert_eq!(results[1]["calls"], json!(0));
}
